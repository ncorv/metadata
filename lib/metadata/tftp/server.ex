defmodule Metadata.TFTP.Server do
  @moduledoc "Read-only TFTP on UDP 69, files loaded into memory at startup."

  use GenServer
  require Logger

  alias Metadata.Net

  @port 69

  defstruct [
    :socket,
    :tftp_host,
    files: %{},
    requests: 0,
    not_found: 0,
    sessions_started: 0,
    session_errors: 0
  ]

  @type t() :: %__MODULE__{
    socket: port() | nil,
    tftp_host: String.t() | nil,
    files: map(),
    requests: non_neg_integer(),
    not_found: non_neg_integer(),
    sessions_started: non_neg_integer(),
    session_errors: non_neg_integer()
  }

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Returns a map describing the current state of the TFTP server."
  @spec status() :: map()
  def status do
    GenServer.call(__MODULE__, :status)
  end

  @doc "Returns the list of filenames loaded into memory."
  @spec files() :: list(String.t())
  def files do
    GenServer.call(__MODULE__, :files)
  end

  @impl true
  def init(_opts) do
    case Application.get_env(:metadata, :tftp_host) do
      nil ->
        Logger.info("TFTP server disabled, set :tftp_host in config to enable")
        {:ok, :disabled}

      tftp_host ->
        root  = tftp_root()
        files = load_files(root)

        Logger.info("TFTP loaded #{map_size(files)} file(s) from #{root}")

        case :gen_udp.open(@port, [:binary, active: true, reuseaddr: true]) do
          {:ok, socket} ->
            Logger.info("TFTP listening on port #{@port}")
            {:ok, %__MODULE__{socket: socket, files: files, tftp_host: tftp_host}}

          {:error, reason} ->
            Logger.error("TFTP failed to bind port #{@port}: #{inspect(reason)}")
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
      case DynamicSupervisor.count_children(Metadata.TFTP.SessionSupervisor) do
        counts when is_map(counts) -> counts[:active] || 0
        _ -> 0
      end

    reply = %{
      state:            :listening,
      tftp_host:        state.tftp_host,
      files_loaded:     map_size(state.files),
      file_names:       Map.keys(state.files),
      requests:         state.requests,
      not_found:        state.not_found,
      sessions_started: state.sessions_started,
      session_errors:   state.session_errors,
      active_sessions:  active_sessions
    }

    {:reply, reply, state}
  end

  def handle_call(:files, _from, :disabled) do
    {:reply, [], :disabled}
  end

  def handle_call(:files, _from, %__MODULE__{} = state) do
    {:reply, Map.keys(state.files), state}
  end

  @impl true
  def handle_info(_, :disabled), do: {:noreply, :disabled}

  def handle_info({:udp, _socket, client_ip, client_port, <<1::16, rest::binary>>}, %__MODULE__{} = state) do
    {filename, _mode, options} = parse_rrq(rest)
    Logger.info("TFTP RRQ #{Net.format_ip(client_ip)}:#{client_port} → #{filename}")

    state = %{state | requests: state.requests + 1}

    case Map.get(state.files, filename) do
      nil ->
        send_error(state.socket, client_ip, client_port, 1, "File not found: #{filename}")
        Logger.warning("TFTP #{filename}: not found (available: #{Map.keys(state.files) |> Enum.join(", ")})")
        {:noreply, %{state | not_found: state.not_found + 1}}

      content ->
        args = %{
          client_ip:   client_ip,
          client_port: client_port,
          filename:    filename,
          content:     content,
          options:     options,
          bind_ip:     state.tftp_host
        }

        case DynamicSupervisor.start_child(Metadata.TFTP.SessionSupervisor, {Metadata.TFTP.Session, args}) do
          {:ok, _pid} ->
            {:noreply, %{state | sessions_started: state.sessions_started + 1}}

          err ->
            Logger.error("TFTP failed to spawn session: #{inspect(err)}")
            {:noreply, %{state | session_errors: state.session_errors + 1}}
        end
    end
  end

  def handle_info({:udp, _socket, client_ip, client_port, <<2::16, _::binary>>}, %__MODULE__{} = state) do
    send_error(state.socket, client_ip, client_port, 2, "Write not supported")
    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp parse_rrq(bin) do
    parts = String.split(bin, <<0>>, trim: false)

    case parts do
      [filename, mode | rest] ->
        options =
          rest
          |> Enum.reject(&(&1 == ""))
          |> Enum.chunk_every(2)
          |> Enum.flat_map(fn
            [k, v] -> [{String.downcase(k), v}]
            _      -> []
          end)
          |> Map.new()

        {filename, mode, options}

      _ ->
        {"", "octet", %{}}
    end
  end

  defp send_error(socket, ip, port, code, msg) do
    :gen_udp.send(socket, ip, port, <<5::16, code::16, msg::binary, 0::8>>)
  end

  defp load_files(root) do
    if File.dir?(root) do
      root
      |> Path.join("**")
      |> Path.wildcard()
      |> Enum.filter(&File.regular?/1)
      |> Enum.into(%{}, fn path ->
        key     = path |> Path.relative_to(root) |> String.replace("\\", "/")
        content = File.read!(path)
        Logger.debug("TFTP loaded #{key} (#{byte_size(content)} bytes)")
        {key, content}
      end)
    else
      Logger.warning("TFTP root #{root} does not exist, run `mix metadata.fetch_ipxe`")
      %{}
    end
  end

  defp tftp_root do
    Application.get_env(:metadata, :tftp_root) ||
      Application.app_dir(:metadata, "priv/tftp")
  end

end
