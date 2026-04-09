defmodule MetadataWeb.BmcVncProxyPlug do
  @moduledoc """
  Plug that intercepts GET /bmc/vnc/ws/:token WebSocket upgrade requests and
  proxies them to the WebSocket endpoint on the corresponding BMC.

  The session is looked up from ETS by token; if found, the full session data
  (vendor, host, port, path, cookies, entry_token) is passed to the WebSocket
  handler for authentication and tunneling.
  """

  import Plug.Conn

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_info: ["bmc", "vnc", "ws", token]} = conn, _opts) do
    case Metadata.BmcVncSessions.get(token) do
      {:ok, session} ->
        # Echo the first Sec-WebSocket-Protocol the client offered so that the
        # AMI H5Viewer does not reject the 101 response (it checks ws.protocol
        # on the open event).  Bandit includes conn.resp_headers in the 101, so
        # setting the header here is all that is required.
        protocols = Plug.Conn.get_req_header(conn, "sec-websocket-protocol")
        protocol_to_echo = protocols |> Enum.flat_map(&String.split(&1, ~r/\s*,\s*/)) |> List.first()

        conn =
          if protocol_to_echo do
            Plug.Conn.put_resp_header(conn, "sec-websocket-protocol", protocol_to_echo)
          else
            conn
          end

        conn
        |> upgrade_adapter(:websocket, {MetadataWeb.BmcVncProxyHandler, session, []})
        |> halt()

      :error ->
        conn
        |> send_resp(404, "BMC VNC session not found or expired")
        |> halt()
    end
  end

  def call(conn, _opts), do: conn
end
