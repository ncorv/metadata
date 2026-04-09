defmodule Metadata.DHCP.Session do
  @moduledoc """
  Tracks one PXE boot handshake from DISCOVER through ACK.

  Each session is spawned by DHCP.Server when a PXE DISCOVER arrives,
  registered by client MAC via Registry so the subsequent REQUEST can
  be routed to the same process. The session owns the full state machine:

      :discover_received → :offer_sent → :request_received → :ack_sent → done

  Sessions self-terminate after a configurable idle timeout (default 30s)
  or immediately after sending an ACK.
  """

  use GenServer
  require Logger

  alias Metadata.DHCP.Packet
  alias Metadata.Net

  @idle_timeout_ms 30_000
  @client_port     68
  @broadcast       {255, 255, 255, 255}

  defstruct [
    :socket,
    :tftp_host,
    :client_mac,
    :client_ip,
    :client_arch,
    :boot_file,
    :xid,
    :timer_ref,
    state: :init,
    events: [],
    started_at: nil
  ]

  @type t() :: %__MODULE__{
    socket: port(),
    tftp_host: String.t(),
    client_mac: String.t(),
    client_ip: String.t() | nil,
    client_arch: non_neg_integer(),
    boot_file: String.t(),
    xid: non_neg_integer(),
    timer_ref: reference() | nil,
    state: atom(),
    events: list(),
    started_at: integer() | nil
  }

  @spec start_link(map()) :: GenServer.on_start()
  def start_link(args) do
    mac = args.client_mac
    GenServer.start_link(__MODULE__, args, name: via(mac))
  end

  @spec child_spec(map()) :: map()
  def child_spec(args) do
    %{
      id:      {__MODULE__, args.client_mac},
      start:   {__MODULE__, :start_link, [args]},
      restart: :transient,
      type:    :worker
    }
  end

  @doc "Returns the status of a session by PID or client MAC."
  @spec status(pid() | binary()) :: map() | nil
  def status(pid) when is_pid(pid) do
    GenServer.call(pid, :status)
  end

  def status(mac) when is_binary(mac) do
    case lookup(mac) do
      pid when is_pid(pid) -> GenServer.call(pid, :status)
      nil -> nil
    end
  end

  @doc "Lists all active DHCP sessions with their status."
  @spec list_active() :: list(map())
  def list_active do
    Metadata.DHCP.SessionSupervisor
    |> DynamicSupervisor.which_children()
    |> Enum.flat_map(fn
      {_, pid, :worker, _} when is_pid(pid) ->
        try do
          [GenServer.call(pid, :status)]
        catch
          :exit, _ -> []
        end

      _ ->
        []
    end)
  end

  @doc "Looks up a session PID by client MAC. Returns pid or nil."
  @spec lookup(binary()) :: pid() | nil
  def lookup(mac) do
    case Registry.lookup(Metadata.DHCP.Registry, mac) do
      [{pid, _}] -> pid
      _ -> nil
    end
  end

  @doc "Dispatches a decoded PXE packet to an existing or new session."
  @spec dispatch(Packet.t(), port(), String.t() | tuple(), tuple() | nil) :: any()
  def dispatch(pkt, socket, tftp_host, client_ip \\ nil) do
    mac = Net.encode_mac(pkt.chaddr)

    case pkt.message_type do
      :discover ->
        # ensure a provision tracker exists for this MAC
        Metadata.Provision.Tracker.ensure_started(mac)

        # kill stale session for this MAC if one exists
        case lookup(mac) do
          nil -> :ok
          old_pid -> DynamicSupervisor.terminate_child(Metadata.DHCP.SessionSupervisor, old_pid)
        end

        args = %{
          socket:     socket,
          tftp_host:  tftp_host,
          client_mac: mac,
          client_ip:  client_ip,
          client_arch: pkt.client_arch,
          xid:        pkt.xid,
          packet:     pkt
        }

        DynamicSupervisor.start_child(Metadata.DHCP.SessionSupervisor, {__MODULE__, args})

      :request ->
        case lookup(mac) do
          nil ->
            # no prior sessio
            args = %{
              socket:     socket,
              tftp_host:  tftp_host,
              client_mac: mac,
              client_ip:  client_ip,
              client_arch: pkt.client_arch,
              xid:        pkt.xid,
              packet:     pkt
            }

            DynamicSupervisor.start_child(Metadata.DHCP.SessionSupervisor, {__MODULE__, args})

          pid ->
            GenServer.cast(pid, {:request, pkt})
            {:ok, pid}
        end

      _ ->
        :ignored
    end
  end

  @impl true
  def init(args) do
    now = System.monotonic_time(:millisecond)

    state = %__MODULE__{
      socket:     args.socket,
      tftp_host:  args.tftp_host,
      client_mac: args.client_mac,
      client_ip:  format_client_ip(args[:client_ip]),
      client_arch: args.client_arch,
      boot_file:  Packet.boot_file(args.client_arch),
      xid:        args.xid,
      started_at: now,
      events:     [{:init, now}]
    }

    send(self(), {:handle_initial, args.packet})
    {:ok, state}
  end

  @impl true
  def handle_call(:status, _from, state) do
    now = System.monotonic_time(:millisecond)

    reply = %{
      pid:         self(),
      client_mac:  state.client_mac,
      client_ip:   state.client_ip,
      client_arch: arch_label(state.client_arch),
      boot_file:   state.boot_file,
      xid:         state.xid,
      state:       state.state,
      elapsed_ms:  now - state.started_at,
      events:      Net.format_events(state.events, state.started_at)
    }

    {:reply, reply, state}
  end

  @impl true
  def handle_info({:handle_initial, pkt}, state) do
    case pkt.message_type do
      :discover ->
        state = record_event(state, :discover_received)
        state = send_offer(pkt, state)
        {:noreply, arm_timer(state)}

      :request ->
        # direct request without prior discover (server restart case)
        state = record_event(state, :request_received)

        if request_for_us?(pkt, state.tftp_host) do
          state = send_ack(pkt, state)
          {:stop, :normal, state}
        else
          {:stop, :normal, state}
        end

      _ ->
        {:stop, :normal, state}
    end
  end

  def handle_info(:idle_timeout, state) do
    Logger.debug("DHCP session #{state.client_mac} timed out in state #{state.state}")
    {:stop, :normal, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  @impl true
  def handle_cast({:request, pkt}, state) do
    state = cancel_timer(state)
    state = record_event(state, :request_received)

    if request_for_us?(pkt, state.tftp_host) do
      state = send_ack(pkt, state)
      {:stop, :normal, state}
    else
      Logger.debug("DHCP REQUEST from #{state.client_mac} not for us, ignoring")
      {:stop, :normal, state}
    end
  end

  defp send_offer(pkt, state) do
    reply = Packet.encode_offer(pkt, state.tftp_host)
    :gen_udp.send(state.socket, @broadcast, @client_port, reply)
    Logger.info("DHCP OFFER → #{state.client_mac} arch=#{arch_label(state.client_arch)} file=#{state.boot_file}")
    record_event(%{state | state: :offer_sent}, :offer_sent)
  end

  defp send_ack(pkt, state) do
    reply = Packet.encode_ack(pkt, state.tftp_host)
    :gen_udp.send(state.socket, @broadcast, @client_port, reply)
    Logger.info("DHCP ACK → #{state.client_mac}")
    record_event(%{state | state: :ack_sent}, :ack_sent)
  end

  defp request_for_us?(%Packet{server_id: nil}, _tftp_host), do: true
  defp request_for_us?(%Packet{server_id: sid}, tftp_host) do
    sid == Packet.ip_to_bin(tftp_host)
  end

  defp arm_timer(state) do
    ref = Process.send_after(self(), :idle_timeout, @idle_timeout_ms)
    %{state | timer_ref: ref}
  end

  defp cancel_timer(%{timer_ref: nil} = state), do: state
  defp cancel_timer(%{timer_ref: ref} = state) do
    Process.cancel_timer(ref)
    receive do
      :idle_timeout -> :ok
    after
      0 -> :ok
    end
    %{state | timer_ref: nil}
  end

  defp record_event(state, event) do
    broadcast_event(state, event)
    %{state | events: [{event, System.monotonic_time(:millisecond)} | state.events]}
  end

  defp broadcast_event(state, event) do
    normalized = Net.normalize_mac(state.client_mac)

    payload = %{
      subsystem: :dhcp,
      event: event,
      client_mac: state.client_mac,
      client_ip: state.client_ip,
      client_arch: arch_label(state.client_arch),
      boot_file: state.boot_file,
      state: state.state,
      timestamp: DateTime.utc_now()
    }

    Phoenix.PubSub.broadcast(Metadata.PubSub, "provision:#{normalized}", {:provision_event, payload})
  end

  @impl true
  def terminate(_reason, %__MODULE__{} = state) do
    now = System.monotonic_time(:millisecond)

    record = %{
      client_mac:  state.client_mac,
      client_ip:   state.client_ip,
      client_arch: arch_label(state.client_arch),
      boot_file:   state.boot_file,
      xid:         state.xid,
      final_state: state.state,
      elapsed_ms:  now - state.started_at,
      events:      Net.format_events(state.events, state.started_at)
    }

    Metadata.History.record(Metadata.DHCP.History, record)
    :ok
  end

  def terminate(_reason, _state), do: :ok

  defp via(mac), do: {:via, Registry, {Metadata.DHCP.Registry, mac}}

  defp format_client_ip(nil), do: nil
  defp format_client_ip(ip) when is_tuple(ip), do: Net.format_ip(ip)
  defp format_client_ip(ip) when is_binary(ip), do: ip

  defp arch_label(0x0000), do: :bios
  defp arch_label(0x0007), do: :efi_x64
  defp arch_label(0x000B), do: :efi_arm64
  defp arch_label(other),  do: other
end
