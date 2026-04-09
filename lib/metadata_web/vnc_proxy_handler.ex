defmodule MetadataWeb.VncProxyHandler do
  @moduledoc """
  WebSock handler that bridges a browser WebSocket connection (noVNC) to the
  VNC TCP port on a hypervisor via an SSH channel.

  ## How it works

  When the browser connects to `/vnc/ws/:token`, `VncProxyPlug` looks up the
  token in `Metadata.VncSessions`, retrieves the hypervisor struct and VNC
  port, then upgrades the HTTP connection to a WebSocket handled by this
  module.

  `init/1` opens an SSH connection to the hypervisor and exec-s
  `socat - TCP:127.0.0.1:<vnc_port>` (falling back to `nc`) in a session
  channel.  `socat` is preferred because plain `nc` (Busybox) does not handle
  bidirectional half-close correctly, which breaks the Windows RFB handshake.
  The SSH connection is kept alive for the duration of the WebSocket session.

  Data flow:
  - Browser → WebSocket binary frame → `handle_in/2` → SSH channel stdin → nc → VNC TCP
  - VNC TCP → nc stdout → SSH channel stdout → `handle_info/2` → WebSocket binary frame → Browser

  On disconnect (tab close, navigate away, VM off, nc exit), `terminate/2`
  closes the SSH connection and cleans up the temp key directory.

  No websockify is needed for this path ... Phoenix acts as the WebSocket-to-TCP
  bridge using Erlang's built-in SSH client.
  """

  @behaviour WebSock

  require Logger

  @timeout_ms 15_000
  @ssh_port 22
  # Initial SSH channel window: 4 MB ... large enough for high-res framebuffer
  # bursts without stalling between window replenishments.
  @channel_window_size 4 * 1024 * 1024
  # Max SSH packet size: 64 KB (common server maximum).
  @channel_packet_size 64 * 1024
  # All filenames the OTP ssh_file module tries, one per algorithm family.
  @key_filenames ~w[id_rsa id_dsa id_ecdsa id_ed25519 id_ed448]

  # ── WebSock callbacks ────────────────────────────────────────────────────────

  @impl true
  def init({hypervisor, vnc_port}) do
    case open_vnc_stream(hypervisor, vnc_port) do
      {:ok, state} ->
        {:ok, state}

      {:error, reason} ->
        Logger.warning("VncProxyHandler: failed to open VNC stream: #{reason}")
        {:stop, reason, %{}}
    end
  end

  @impl true
  def handle_in({data, opcode: :binary}, state) do
    forward_to_vnc(data, state)
  end

  def handle_in({data, opcode: :text}, state) do
    # noVNC may send text frames during handshake negotiation
    forward_to_vnc(data, state)
  end

  def handle_in({_data, opcode: :ping}, state) do
    {:ok, state}
  end

  def handle_in({_data, opcode: :pong}, state) do
    {:ok, state}
  end

  def handle_in({_data, opcode: _other}, state) do
    {:ok, state}
  end

  @impl true
  def handle_info({:ssh_cm, conn, {:data, ch, 0, data}}, state) do
    # stdout from TCP relay → send as binary frame to browser.
    # Replenish the SSH channel window by exactly the number of bytes consumed;
    # without this the remote window fills up (~64 KB) and data stops flowing,
    # causing the display to freeze under heavy framebuffer activity.
    :ssh_connection.adjust_window(conn, ch, byte_size(data))
    {:push, {:binary, data}, state}
  end

  def handle_info({:ssh_cm, _conn, {:data, _ch, 1, _data}}, state) do
    # stderr ... ignore (nc is quiet on success)
    {:ok, state}
  end

  def handle_info({:ssh_cm, _conn, {:eof, _ch}}, state) do
    # nc received EOF (VNC connection closed) ... close WebSocket cleanly
    {:stop, :normal, state}
  end

  def handle_info({:ssh_cm, _conn, {:closed, _ch}}, state) do
    {:stop, :normal, state}
  end

  def handle_info({:ssh_cm, _conn, {:exit_status, _ch, _code}}, state) do
    # nc exit status ... handled via :eof/:closed
    {:ok, state}
  end

  def handle_info({:ssh_cm, _conn, _other}, state) do
    {:ok, state}
  end

  def handle_info(msg, state) do
    Logger.debug("VncProxyHandler unexpected message: #{inspect(msg)}")
    {:ok, state}
  end

  @impl true
  def terminate(_reason, state) do
    if conn = state[:conn] do
      try do
        :ssh_connection.send_eof(conn, state.channel)
      catch
        _, _ -> :ok
      end

      :ssh.close(conn)
    end

    if tmp = state[:tmp_dir] do
      File.rm_rf(tmp)
    end

    :ok
  end

  # ── Private helpers ──────────────────────────────────────────────────────────

  defp forward_to_vnc(data, state) do
    case :ssh_connection.send(state.conn, state.channel, data, @timeout_ms) do
      :ok -> {:ok, state}
      {:error, reason} ->
        Logger.warning("VncProxyHandler: SSH send failed: #{inspect(reason)}")
        {:stop, :normal, state}
    end
  end

  defp open_vnc_stream(hypervisor, vnc_port) do
    # socat handles bidirectional half-close correctly; plain nc (especially
    # Busybox nc) closes the whole connection on stdin EOF, which breaks Windows
    # RFB handshake.  Fall back to nc if socat is absent.
    cmd =
      String.to_charlist(
        "socat - TCP:127.0.0.1:#{vnc_port} 2>/dev/null || nc 127.0.0.1 #{vnc_port}"
      )

    with {:ok, tmp_dir} <- write_key_to_tmp(hypervisor.ssh_private_key),
         {:ok, conn} <- connect_ssh(hypervisor, tmp_dir) do
      # conn is open ... any failure from here on must close it.
      open_channel_and_exec(conn, tmp_dir, cmd)
    end
  end

  # Opens an SSH session channel and execs `cmd`.  Closes conn + cleans tmp_dir
  # on any failure so callers never need to track partial SSH state.
  # The large initial window avoids stalling during high-bandwidth framebuffer
  # bursts before the first adjust_window replenishment arrives.
  defp open_channel_and_exec(conn, tmp_dir, cmd) do
    with {:ok, ch} <-
           :ssh_connection.session_channel(
             conn,
             @channel_window_size,
             @channel_packet_size,
             @timeout_ms
           ),
         :success <- :ssh_connection.exec(conn, ch, cmd, @timeout_ms) do
      {:ok, %{conn: conn, channel: ch, tmp_dir: tmp_dir}}
    else
      {:error, reason} ->
        :ssh.close(conn)
        File.rm_rf(tmp_dir)
        {:error, reason}

      other ->
        :ssh.close(conn)
        File.rm_rf(tmp_dir)
        {:error, "Unexpected SSH result: #{inspect(other)}"}
    end
  end

  defp connect_ssh(%{ip_address: ip, ssh_username: user}, tmp_dir) do
    opts = [
      user: String.to_charlist(user),
      auth_methods: ~c"publickey",
      user_dir: String.to_charlist(tmp_dir),
      silently_accept_hosts: true,
      connect_timeout: @timeout_ms,
      user_interaction: false,
      quiet_mode: true
    ]

    case :ssh.connect(String.to_charlist(ip), @ssh_port, opts, @timeout_ms) do
      {:ok, conn} ->
        {:ok, conn}

      {:error, reason} ->
        File.rm_rf(tmp_dir)
        {:error, "SSH connect to #{ip} failed: #{inspect(reason)}"}
    end
  end

  defp write_key_to_tmp(pem_key) do
    tmp_dir =
      Path.join(
        System.tmp_dir!(),
        "metadata_vnc_#{:erlang.unique_integer([:positive, :monotonic])}"
      )

    try do
      File.mkdir!(tmp_dir)
      File.chmod!(tmp_dir, 0o700)

      for name <- @key_filenames do
        path = Path.join(tmp_dir, name)
        File.write!(path, pem_key)
        File.chmod!(path, 0o400)
      end

      File.write!(Path.join(tmp_dir, "known_hosts"), "")
      {:ok, tmp_dir}
    rescue
      e ->
        File.rm_rf(tmp_dir)
        {:error, "SSH key setup failed: #{Exception.message(e)}"}
    end
  end
end
