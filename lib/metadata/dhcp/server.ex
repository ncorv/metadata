defmodule Metadata.DHCP.Server do
  @moduledoc """
  UDP listener on port 67. Decodes incoming DHCP packets and dispatches
  PXE clients to DHCP.Session processes. Owns no protocol logic itself.
  """

  use GenServer
  require Logger

  alias Metadata.DHCP.{Packet, Session}
  alias Metadata.Net

  @port 67

  defstruct [
    :socket,
    :tftp_host,
    packets_received: 0,
    pxe_dispatched: 0,
    non_pxe_ignored: 0,
    decode_errors: 0
  ]

  @type t() :: %__MODULE__{
    socket: port() | nil,
    tftp_host: String.t() | nil,
    packets_received: non_neg_integer(),
    pxe_dispatched: non_neg_integer(),
    non_pxe_ignored: non_neg_integer(),
    decode_errors: non_neg_integer()
  }

  # -- public API --

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Returns a map describing the current state of the DHCP listener."
  @spec status() :: map()
  def status do
    GenServer.call(__MODULE__, :status)
  end

  # -- callbacks --

  @impl true
  def init(_opts) do
    case Application.get_env(:metadata, :tftp_host) do
      nil ->
        Logger.info("DHCP proxy disabled set :tftp_host in config to enable")
        {:ok, :disabled}

      tftp_host ->
        interface = Application.get_env(:metadata, :pxe_interface, "0.0.0.0")
        ip        = Net.parse_ip(interface)

        case :gen_udp.open(@port, [:binary, active: true, reuseaddr: true, broadcast: true, ip: ip]) do
          {:ok, socket} ->
            Logger.info("DHCP proxy listening on #{interface}:#{@port}, advertising #{tftp_host}")
            {:ok, %__MODULE__{socket: socket, tftp_host: tftp_host}}

          {:error, reason} ->
            Logger.error("DHCP proxy failed to bind port #{@port}: #{inspect(reason)}  is CAP_NET_BIND_SERVICE set?")
            {:stop, reason}
        end
    end
  end

  @impl true
  def handle_call(:status, _from, :disabled) do
    {:reply, %{state: :disabled}, :disabled}
  end

  def handle_call(:status, _from, %__MODULE__{} = state) do
    active_sessions =
      case DynamicSupervisor.count_children(Metadata.DHCP.SessionSupervisor) do
        counts when is_map(counts) -> counts[:active] || 0
        _ -> 0
      end

    reply = %{
      state:            :listening,
      tftp_host:        state.tftp_host,
      packets_received: state.packets_received,
      pxe_dispatched:   state.pxe_dispatched,
      non_pxe_ignored:  state.non_pxe_ignored,
      decode_errors:    state.decode_errors,
      active_sessions:  active_sessions
    }

    {:reply, reply, state}
  end

  @impl true
  def handle_info(_, :disabled), do: {:noreply, :disabled}

  def handle_info({:udp, _socket, client_ip, _port, data}, %__MODULE__{} = state) do
    state = %{state | packets_received: state.packets_received + 1}

    case Packet.decode(data) do
      {:ok, pkt} when pkt.op == 1 ->
        if Packet.pxe_client?(pkt) do
          Session.dispatch(pkt, state.socket, state.tftp_host, client_ip)
          {:noreply, %{state | pxe_dispatched: state.pxe_dispatched + 1}}
        else
          {:noreply, %{state | non_pxe_ignored: state.non_pxe_ignored + 1}}
        end

      {:ok, _} ->
        {:noreply, state}

      {:error, _} ->
        {:noreply, %{state | decode_errors: state.decode_errors + 1}}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

end
