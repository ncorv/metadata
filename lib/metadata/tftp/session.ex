defmodule Metadata.TFTP.Session do
  @moduledoc """
  Tracks one TFTP file transfer from RRQ through final ACK.

  Each session is a GenServer that owns a dedicated UDP socket for
  the transfer. The state machine:

      :negotiating → :transferring → :complete
                   ↘ :timed_out

  Status includes block-level progress, bytes transferred, retransmit
  history, and computed transfer rate.
  """

  use GenServer
  require Logger

  alias Metadata.Net

  @default_block_size 512
  @ack_timeout_ms     5_000
  @max_retries        3

  defstruct [
    :socket, :client_ip, :client_port, :filename,
    :content, :block_size, :blocks, :current_block, :timer_ref,
    :started_at,
    state: :init,
    oack_pending: false,
    retries: 0,
    total_retries: 0,
    bytes_sent: 0,
    retransmits: [],
    events: []
  ]

  @type t() :: %__MODULE__{
    socket: port(),
    client_ip: tuple(),
    client_port: non_neg_integer(),
    filename: String.t(),
    content: binary(),
    block_size: non_neg_integer(),
    blocks: list(binary()),
    current_block: non_neg_integer() | nil,
    timer_ref: reference() | nil,
    started_at: integer(),
    state: atom(),
    oack_pending: boolean(),
    retries: non_neg_integer(),
    total_retries: non_neg_integer(),
    bytes_sent: non_neg_integer(),
    retransmits: list(),
    events: list()
  }

  @spec start_link(map()) :: GenServer.on_start()
  def start_link(args) do
    GenServer.start_link(__MODULE__, args)
  end

  @spec child_spec(map()) :: map()
  def child_spec(args) do
    %{
      id:      {__MODULE__, make_ref()},
      start:   {__MODULE__, :start_link, [args]},
      restart: :transient,
      type:    :worker
    }
  end

  @doc "Returns a map describing the current state of this transfer."
  @spec status(pid()) :: map()
  def status(pid) do
    GenServer.call(pid, :status)
  end

  @doc "Lists all active TFTP sessions with their status."
  @spec list_active() :: list(map())
  def list_active do
    Metadata.TFTP.SessionSupervisor
    |> DynamicSupervisor.which_children()
    |> Enum.flat_map(fn
      {_, pid, :worker, _} when is_pid(pid) ->
        try do
          [status(pid)]
        catch
          :exit, _ -> []
        end

      _ ->
        []
    end)
  end

  @impl true
  def init(args) do
    bind_ip = Net.parse_ip(Map.get(args, :bind_ip, "0.0.0.0"))
    {:ok, socket} = :gen_udp.open(0, [:binary, active: true, ip: bind_ip])

    block_size =
      case Map.get(args.options, "blksize") do
        nil -> @default_block_size
        v   -> min(String.to_integer(v), 1468)
      end

    now = System.monotonic_time(:millisecond)

    state = %__MODULE__{
      socket:      socket,
      client_ip:   args.client_ip,
      client_port: args.client_port,
      filename:    args.filename,
      content:     args.content,
      block_size:  block_size,
      blocks:      chunk_file(args.content, block_size),
      started_at:  now,
      events:      [{:init, now}]
    }

    send(self(), {:start, args.options})
    {:ok, state}
  end

  @impl true
  def handle_call(:status, _from, state) do
    now          = System.monotonic_time(:millisecond)
    total_blocks = length(state.blocks)
    current      = state.current_block || 0
    total_bytes  = byte_size(state.content)
    elapsed_ms   = now - state.started_at
    rate_bps     = if elapsed_ms > 0, do: Float.round(state.bytes_sent / elapsed_ms * 1000, 1), else: 0.0

    reply = %{
      pid:            self(),
      state:          state.state,
      filename:       state.filename,
      client:         Net.format_ip(state.client_ip),
      client_port:    state.client_port,
      block_size:     state.block_size,
      total_blocks:   total_blocks,
      current_block:  current,
      progress_pct:   if(total_blocks > 0, do: Float.round(current / total_blocks * 100, 1), else: 0.0),
      total_bytes:    total_bytes,
      bytes_sent:     state.bytes_sent,
      transfer_rate:  rate_bps,
      retries:        state.total_retries,
      retransmits:    Enum.reverse(state.retransmits),
      elapsed_ms:     elapsed_ms,
      events:         Net.format_events(state.events, state.started_at)
    }

    {:reply, reply, state}
  end

  @impl true
  def handle_info({:start, options}, state) do
    state =
      if map_size(options) > 0 do
        send_oack(state, options)
        state
        |> record_event(:oack_sent)
        |> Map.merge(%{current_block: 0, oack_pending: true, state: :negotiating})
      else
        state = send_data(state, 1)
        state
        |> record_event(:data_block_1)
        |> Map.merge(%{current_block: 1, state: :transferring})
      end

    {:noreply, arm_timer(state)}
  end

  def handle_info({:udp, _sock, _ip, _port, <<4::16, block_num::16>>}, state) do
    state = disarm_timer(state)

    cond do
      state.oack_pending and block_num == 0 ->
        state = send_data(%{state | oack_pending: false}, 1)

        state =
          state
          |> record_event(:oack_acked)
          |> Map.merge(%{current_block: 1, retries: 0, state: :transferring})

        {:noreply, arm_timer(state)}

      not state.oack_pending and block_num == state.current_block ->
        next = block_num + 1

        if next > length(state.blocks) do
          Logger.debug("TFTP #{state.filename}: complete (#{byte_size(state.content)} bytes)")
          state = record_event(%{state | state: :complete}, :complete)
          {:stop, :normal, state}
        else
          state = send_data(state, next)

          state =
            state
            |> Map.merge(%{current_block: next, retries: 0})

          {:noreply, arm_timer(state)}
        end

      true ->
        {:noreply, arm_timer(state)}
    end
  end

  def handle_info(:ack_timeout, state) do
    if state.retries >= @max_retries do
      Logger.debug("TFTP #{state.filename}: timed out after #{@max_retries} retries, giving up")
      state = record_event(%{state | state: :timed_out}, :timed_out)
      {:stop, :normal, state}
    else
      Logger.debug("TFTP #{state.filename}: retransmitting block #{state.current_block}")

      if state.oack_pending do
        state = record_event(%{state | state: :timed_out}, :oack_timeout)
        {:stop, :normal, state}
      else
        send_data(state, state.current_block)

        state = %{state |
          retries: state.retries + 1,
          total_retries: state.total_retries + 1,
          retransmits: [state.current_block | state.retransmits]
        }

        state = record_event(state, {:retransmit, state.current_block})
        {:noreply, arm_timer(state)}
      end
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp send_data(state, block_num) do
    data   = Enum.at(state.blocks, block_num - 1, <<>>)
    packet = <<3::16, block_num::16, data::binary>>
    :gen_udp.send(state.socket, state.client_ip, state.client_port, packet)
    %{state | bytes_sent: state.bytes_sent + byte_size(data)}
  end

  defp send_oack(state, options) do
    body =
      options
      |> Enum.flat_map(fn
        {"blksize", _v}  -> ["blksize", <<0>>, "#{state.block_size}", <<0>>]
        {"tsize",   _v}  -> ["tsize",   <<0>>, "#{byte_size(state.content)}", <<0>>]
        {"timeout", v}   -> ["timeout", <<0>>, v, <<0>>]
        _                -> []
      end)
      |> IO.iodata_to_binary()

    :gen_udp.send(state.socket, state.client_ip, state.client_port, <<6::16, body::binary>>)
  end

  defp arm_timer(state) do
    ref = Process.send_after(self(), :ack_timeout, @ack_timeout_ms)
    %{state | timer_ref: ref}
  end

  defp disarm_timer(%{timer_ref: ref} = state) when not is_nil(ref) do
    Process.cancel_timer(ref)
    receive do
      :ack_timeout -> :ok
    after
      0 -> :ok
    end
    %{state | timer_ref: nil}
  end

  defp disarm_timer(state), do: state

  defp record_event(state, event) do
    broadcast_event(state, event)
    %{state | events: [{event, System.monotonic_time(:millisecond)} | state.events]}
  end

  defp broadcast_event(state, event) do
    client_ip = Net.format_ip(state.client_ip)

    # reverse-lookup MAC from DHCP history by client IP
    macs = mac_for_ip(client_ip)

    payload = %{
      subsystem: :tftp,
      event: event,
      filename: state.filename,
      client: client_ip,
      bytes_sent: state.bytes_sent,
      total_bytes: byte_size(state.content),
      block: state.current_block,
      total_blocks: length(state.blocks),
      state: state.state,
      timestamp: DateTime.utc_now()
    }

    Enum.each(macs, fn mac ->
      Phoenix.PubSub.broadcast(Metadata.PubSub, "provision:#{mac}", {:provision_event, payload})
    end)

    # also broadcast on IP topic as fallback
    Phoenix.PubSub.broadcast(Metadata.PubSub, "provision:tftp:#{client_ip}", {:provision_event, payload})
  end

  defp mac_for_ip(ip) do
    Metadata.History.all(Metadata.DHCP.History)
    |> Enum.filter(fn e -> Map.get(e, :client_ip) == ip end)
    |> Enum.map(fn e -> Net.normalize_mac(e.client_mac) end)
    |> Enum.uniq()
  end

  @impl true
  def terminate(_reason, %__MODULE__{} = state) do
    now        = System.monotonic_time(:millisecond)
    elapsed_ms = now - state.started_at
    rate_bps   = if elapsed_ms > 0, do: Float.round(state.bytes_sent / elapsed_ms * 1000, 1), else: 0.0

    record = %{
      filename:      state.filename,
      client:        Net.format_ip(state.client_ip),
      client_port:   state.client_port,
      final_state:   state.state,
      block_size:    state.block_size,
      total_blocks:  length(state.blocks),
      total_bytes:   byte_size(state.content),
      bytes_sent:    state.bytes_sent,
      transfer_rate: rate_bps,
      total_retries: state.total_retries,
      retransmits:   Enum.reverse(state.retransmits),
      elapsed_ms:    elapsed_ms,
      events:        Net.format_events(state.events, state.started_at)
    }

    Metadata.History.record(Metadata.TFTP.History, record)
    :ok
  end

  def terminate(_reason, _state), do: :ok

  @doc false
  @spec chunk_file(binary(), non_neg_integer()) :: list(binary())
  def chunk_file(content, size), do: do_chunk(content, size, [])

  defp do_chunk(bin, size, acc) do
    cond do
      byte_size(bin) > size ->
        <<chunk::binary-size(size), rest::binary>> = bin
        do_chunk(rest, size, [chunk | acc])

      byte_size(bin) == size ->
        Enum.reverse([<<>>, bin | acc])

      true ->
        Enum.reverse([bin | acc])
    end
  end
end
