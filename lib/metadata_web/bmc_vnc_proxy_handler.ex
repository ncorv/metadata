defmodule MetadataWeb.BmcVncProxyHandler do
  @moduledoc """
  WebSock handler that bridges a browser WebSocket to a BMC's WebSocket.

  Uses raw `:ssl` sockets with a manual WebSocket handshake because the `:gun`
  library fails to complete WebSocket upgrades against Supermicro BMCs (the BMC
  closes the connection during gun's upgrade flow, though raw SSL + manual
  handshake works perfectly).

  ## Protocol flow

  1. Browser opens WebSocket to Phoenix at `/bmc/vnc/ws/:token`
  2. `init/1` receives the session map from ETS, opens a TLS connection to the
     BMC, and performs a manual RFC 6455 WebSocket handshake
  3. Binary frames are forwarded bidirectionally:
     - Browser → `handle_in/2` → `:ssl.send` → BMC
     - BMC → `:ssl` active messages → `handle_info/2` → browser push

  ## Frame format

  WebSocket frames are encoded/decoded per RFC 6455. Client-to-server frames
  are masked; server-to-client frames from the BMC are unmasked (as the BMC
  is the server). We re-send BMC frames to the browser as raw binary pushes
  (Phoenix/Cowboy handles the framing on the browser side).
  """

  @behaviour WebSock

  import Bitwise
  require Logger

  @connect_timeout_ms 10_000
  @handshake_timeout_ms 10_000

  @type session :: %{
          vendor: :supermicro | :asrock,
          host: String.t(),
          cookies: String.t(),
          auth_token: String.t() | nil,
          csrf_token: String.t() | nil,
          privilege: non_neg_integer(),
          ws_port: non_neg_integer(),
          ws_path: String.t(),
          entry_token: String.t() | nil
        }

  @type state :: %{
          ssl_socket: :ssl.sslsocket(),
          buffer: binary(),
          host: String.t(),
          vendor: atom()
        }


  @impl true
  def init(session) when is_map(session) do
    case connect_and_upgrade(session) do
      {:ok, ssl_socket, trailing} ->
        # Switch to active mode so we receive BMC data as messages
        :ssl.setopts(ssl_socket, [{:active, true}])

        Logger.info(
          "BmcVncProxy: connected to #{session.vendor} BMC at #{session.host}:#{session.ws_port}" <>
            " (#{byte_size(trailing)} trailing bytes from handshake)"
        )

        state = %{
          ssl_socket: ssl_socket,
          buffer: <<>>,
          host: session.host,
          vendor: session.vendor,
          connected_at: System.monotonic_time(:millisecond)
        }

        Logger.debug("BmcVncProxy: init/1 built state, trailing=#{byte_size(trailing)}B for #{session.host}")

        # If the BMC sent WebSocket frame data in the same TCP segment as the
        # HTTP 101 response, process it now so the first RFB frames aren't lost.
        try do
          case trailing do
            <<>> ->
              Logger.debug("BmcVncProxy: init returning {:ok, state} for #{session.host}")
              {:ok, state}

            data ->
              {frames, rest} = decode_ws_frames(data)

              pushes =
                frames
                |> Enum.map(fn
                  {:binary, payload} -> {:binary, payload}
                  {:text, payload} -> {:text, payload}
                  {:continuation, payload} -> {:binary, payload}
                  {:ping, payload} ->
                    pong = encode_ws_frame(:pong, payload)
                    :ssl.send(ssl_socket, pong)
                    nil
                  {:pong, _} -> nil
                  {:close, _} -> nil
                  {_unknown, _} -> nil
                end)
                |> Enum.reject(&is_nil/1)

              Logger.debug(
                "BmcVncProxy: init trailing frames=#{length(frames)} pushes=#{length(pushes)} rest=#{byte_size(rest)}B for #{session.host}"
              )

              case pushes do
                [] -> {:ok, %{state | buffer: rest}}
                frames_to_push -> {:push, frames_to_push, %{state | buffer: rest}}
              end
          end
        rescue
          e ->
            Logger.error(
              "BmcVncProxy: CRASH in init/1 after connect for #{session.host}: " <>
                Exception.message(e) <>
                "\n" <> Exception.format_stacktrace(__STACKTRACE__)
            )

            {:stop, :normal, %{}}
        end

      {:error, reason} ->
        Logger.warning("BmcVncProxy: failed to connect to BMC: #{reason}")
        {:stop, :normal, %{}}
    end
  end


  @impl true
  def handle_in({data, opcode: :binary}, state) do
    Logger.debug(
      "BmcVncProxy: browser→BMC #{byte_size(data)}B"
    )

    # Wrap in a WebSocket binary frame (masked, as we are the client)
    frame = encode_ws_frame(:binary, data)

    case :ssl.send(state.ssl_socket, frame) do
      :ok ->
        {:ok, state}

      {:error, reason} ->
        Logger.warning("BmcVncProxy: ssl.send failed: #{inspect(reason)}")
        {:stop, :normal, state}
    end
  end

  def handle_in({data, opcode: :text}, state) do
    frame = encode_ws_frame(:text, data)
    :ssl.send(state.ssl_socket, frame)
    {:ok, state}
  end

  def handle_in(_, state), do: {:ok, state}


  @impl true
  def handle_info({:ssl, _socket, data}, state) do
    Logger.debug(
      "BmcVncProxy: BMC→browser #{byte_size(data)}B"
    )

    # Accumulate data and parse WebSocket frames
    buffer = state.buffer <> data
    {frames, rest} = decode_ws_frames(buffer)

    pushes =
      Enum.map(frames, fn
        {:binary, payload} -> {:binary, payload}
        {:text, payload} -> {:text, payload}
        {:continuation, payload} -> {:binary, payload}
        {:ping, payload} ->
          # Respond to BMC pings with pong
          pong = encode_ws_frame(:pong, payload)
          :ssl.send(state.ssl_socket, pong)
          nil
        {:pong, _} -> nil
        {:close, payload} ->
          Logger.info(
            "BmcVncProxy: BMC sent close frame (#{state.host}) " <>
              "payload=#{Base.encode16(payload)}"
          )
          nil
        {type, payload} ->
          Logger.info("BmcVncProxy: unknown frame type #{type} #{byte_size(payload)}B")
          nil
      end)
      |> Enum.reject(&is_nil/1)

    case pushes do
      [] ->
        {:ok, %{state | buffer: rest}}

      [single] ->
        {:push, single, %{state | buffer: rest}}

      multiple ->
        {:push, multiple, %{state | buffer: rest}}
    end
  end

  def handle_info({:ssl_closed, _socket}, state) do
    uptime = System.monotonic_time(:millisecond) - state.connected_at
    Logger.info("BmcVncProxy: ssl_closed from #{state.host} after #{uptime}ms")
    {:stop, :normal, state}
  end

  def handle_info({:ssl_error, _socket, reason}, state) do
    Logger.warning("BmcVncProxy: TLS error from #{state.host}: #{inspect(reason)}")
    {:stop, :normal, state}
  end

  def handle_info(msg, state) do
    Logger.debug("BmcVncProxy: handle_info UNHANDLED #{inspect(msg, limit: 3)} for #{Map.get(state, :host, "?")}")
    {:ok, state}
  end


  @impl true
  def terminate(_reason, state) do
    if socket = state[:ssl_socket] do
      # Send CMD_STOP_SESSION_IMMEDIATE (AMI KVM command 8) to the BMC before
      # closing the WebSocket. Without this, the BMC keeps the KVM session slot
      # occupied until its internal keep-alive timeout (~20s), rejecting new
      # connections with CMD_CONNECTION_FAILED(59) in the meantime.
      #
      # Packet format (8 bytes, little-endian):
      #   uint16 command = 8 (CMD_STOP_SESSION_IMMEDIATE)
      #   uint32 payload_size = 0
      #   uint16 flags = 0
      stop_cmd = <<8, 0, 0, 0, 0, 0, 0, 0>>
      stop_frame = encode_ws_frame(:binary, stop_cmd)

      try do
        :ssl.send(socket, stop_frame)
        # Brief pause so the BMC processes the stop before we close the socket
        Process.sleep(100)
      catch
        _, _ -> :ok
      end

      # Now send a proper WebSocket close frame
      close_frame = encode_ws_frame(:close, <<3::16>>)

      try do
        :ssl.send(socket, close_frame)
      catch
        _, _ -> :ok
      end

      :ssl.close(socket)
    end

    :ok
  end


  @spec connect_and_upgrade(session()) ::
          {:ok, :ssl.sslsocket(), binary()} | {:error, String.t()}
  defp connect_and_upgrade(session) do
    host_cl = String.to_charlist(session.host)
    port = session.ws_port

    # ALPN is intentionally omitted ... some BMC TLS stacks mishandle it and
    # close the connection before the WebSocket handshake.  TLS 1.3 is allowed
    # so the negotiation matches what httpc uses in KvmSession.
    tls_opts = [
      {:verify, :verify_none},
      {:versions, [:"tlsv1.2", :"tlsv1.3"]},
      :binary,
      {:active, false},
      {:packet, :raw}
    ]

    Logger.info(
      "BmcVncProxy: TLS connect → #{session.host}:#{port} (#{session.vendor})"
    )

    with {:ok, socket} <- :ssl.connect(host_cl, port, tls_opts, @connect_timeout_ms),
         :ok <- send_ws_upgrade(socket, session),
         {:ok, trailing} <- recv_ws_upgrade(socket) do
      Logger.info(
        "BmcVncProxy: WS upgrade OK → #{session.host} (#{byte_size(trailing)} trailing bytes)"
      )

      {:ok, socket, trailing}
    else
      {:error, reason} when is_atom(reason) ->
        Logger.warning("BmcVncProxy: TLS connect failed → #{session.host}: #{reason}")
        {:error, "TLS connect failed: #{reason}"}

      {:error, {:tls_alert, _} = alert} ->
        Logger.warning("BmcVncProxy: TLS alert → #{session.host}: #{inspect(alert)}")
        {:error, "TLS alert: #{inspect(alert)}"}

      {:error, reason} ->
        Logger.warning(
          "BmcVncProxy: upgrade failed → #{session.host}: #{inspect(reason)}"
        )

        {:error, inspect(reason)}
    end
  end

  @spec send_ws_upgrade(:ssl.sslsocket(), session()) :: :ok | {:error, String.t()}
  defp send_ws_upgrade(socket, session) do
    key = Base.encode64(:crypto.strong_rand_bytes(16))
    path = session.ws_path
    host_header = "#{session.host}:#{session.ws_port}"

    auth_header = ws_auth_header(session)

    request =
      "GET #{path} HTTP/1.1\r\n" <>
        "Host: #{host_header}\r\n" <>
        "Upgrade: websocket\r\n" <>
        "Connection: Upgrade\r\n" <>
        "Sec-WebSocket-Key: #{key}\r\n" <>
        "Sec-WebSocket-Version: 13\r\n" <>
        "Sec-WebSocket-Protocol: binary, base64\r\n" <>
        auth_header <>
        "User-Agent: Mozilla/5.0\r\n" <>
        "Origin: https://#{session.host}\r\n" <>
        "\r\n"

    case :ssl.send(socket, request) do
      :ok -> :ok
      {:error, reason} -> {:error, "Failed to send upgrade: #{inspect(reason)}"}
    end
  end

  @spec ws_auth_header(session()) :: String.t()
  defp ws_auth_header(%{vendor: :supermicro, cookies: cookies}) do
    "Cookie: #{cookies}\r\n"
  end

  # ASRock's /kvm WebSocket endpoint is part of the web application layer ...
  # it validates sessions via the QSESSIONID cookie, not the Redfish X-Auth-Token.
  # X-Auth-Token only works for Redfish API endpoints (/redfish/v1/*).
  defp ws_auth_header(%{vendor: :asrock, cookies: cookies})
       when is_binary(cookies) and cookies != "" do
    "Cookie: #{cookies}\r\n"
  end

  defp ws_auth_header(%{cookies: cookies}) when is_binary(cookies) and cookies != "" do
    "Cookie: #{cookies}\r\n"
  end

  defp ws_auth_header(_), do: ""

  # Returns {:ok, trailing_bytes} where trailing_bytes is any WebSocket frame
  # data that arrived in the same TCP segment as the HTTP 101 response.
  @spec recv_ws_upgrade(:ssl.sslsocket()) :: {:ok, binary()} | {:error, String.t()}
  defp recv_ws_upgrade(socket) do
    recv_until_headers(socket, <<>>, @handshake_timeout_ms)
  end

  @spec recv_until_headers(:ssl.sslsocket(), binary(), non_neg_integer()) ::
          {:ok, binary()} | {:error, String.t()}
  defp recv_until_headers(socket, acc, timeout) do
    case :ssl.recv(socket, 0, timeout) do
      {:ok, data} ->
        combined = acc <> data

        case :binary.split(combined, "\r\n\r\n") do
          [before_body, trailing] ->
            # Got full HTTP headers ... check for 101, return any trailing data
            [status_line | _] = String.split(before_body, "\r\n", parts: 2)

            if String.contains?(status_line, "101") do
              {:ok, trailing}
            else
              {:error, "WebSocket upgrade rejected: #{String.trim(status_line)}"}
            end

          [_incomplete] ->
            # Haven't seen \r\n\r\n yet, keep reading
            recv_until_headers(socket, combined, timeout)
        end

      {:error, :timeout} ->
        {:error, "Timeout waiting for WebSocket upgrade response"}

      {:error, reason} ->
        {:error, "Failed to receive upgrade response: #{inspect(reason)}"}
    end
  end


  @spec encode_ws_frame(atom(), binary()) :: binary()
  defp encode_ws_frame(opcode, payload) do
    op =
      case opcode do
        :text -> 0x1
        :binary -> 0x2
        :close -> 0x8
        :ping -> 0x9
        :pong -> 0xA
      end

    mask_key = :crypto.strong_rand_bytes(4)
    masked_payload = mask_payload(payload, mask_key)
    len = byte_size(payload)

    # FIN bit + opcode, MASK bit + length
    header =
      cond do
        len < 126 ->
          <<0x80 ||| op, 0x80 ||| len>>

        len < 65536 ->
          <<0x80 ||| op, 0x80 ||| 126, len::16>>

        true ->
          <<0x80 ||| op, 0x80 ||| 127, len::64>>
      end

    header <> mask_key <> masked_payload
  end

  @spec mask_payload(binary(), binary()) :: binary()
  defp mask_payload(payload, <<m0, m1, m2, m3>>) do
    mask = <<m0, m1, m2, m3>>
    mask_len = byte_size(payload)
    # Repeat mask key to match payload length
    full_mask = :binary.copy(mask, div(mask_len, 4) + 1)
    :crypto.exor(payload, binary_part(full_mask, 0, mask_len))
  end


  @spec decode_ws_frames(binary()) :: {[{atom(), binary()}], binary()}
  defp decode_ws_frames(data) do
    decode_ws_frames(data, [])
  end

  defp decode_ws_frames(data, acc) when byte_size(data) < 2 do
    {Enum.reverse(acc), data}
  end

  defp decode_ws_frames(<<fin_op, mask_len, rest::binary>> = data, acc) do
    _fin = fin_op &&& 0x80
    opcode = fin_op &&& 0x0F
    masked = mask_len &&& 0x80
    len = mask_len &&& 0x7F

    {payload_len, header_rest} =
      cond do
        len < 126 ->
          {len, rest}

        len == 126 and byte_size(rest) >= 2 ->
          <<ext_len::16, r::binary>> = rest
          {ext_len, r}

        len == 127 and byte_size(rest) >= 8 ->
          <<ext_len::64, r::binary>> = rest
          {ext_len, r}

        true ->
          # Not enough data for extended length
          {nil, rest}
      end

    cond do
      payload_len == nil ->
        {Enum.reverse(acc), data}

      masked != 0 and byte_size(header_rest) < payload_len + 4 ->
        {Enum.reverse(acc), data}

      masked != 0 ->
        <<mask_key::binary-size(4), payload::binary-size(payload_len), remaining::binary>> =
          header_rest

        unmasked = mask_payload(payload, mask_key)
        frame = {opcode_atom(opcode), unmasked}
        decode_ws_frames(remaining, [frame | acc])

      byte_size(header_rest) < payload_len ->
        {Enum.reverse(acc), data}

      true ->
        <<payload::binary-size(payload_len), remaining::binary>> = header_rest
        frame = {opcode_atom(opcode), payload}
        decode_ws_frames(remaining, [frame | acc])
    end
  end

  @spec opcode_atom(non_neg_integer()) :: atom()
  defp opcode_atom(0x0), do: :continuation
  defp opcode_atom(0x1), do: :text
  defp opcode_atom(0x2), do: :binary
  defp opcode_atom(0x8), do: :close
  defp opcode_atom(0x9), do: :ping
  defp opcode_atom(0xA), do: :pong
  defp opcode_atom(_), do: :unknown
end
