defmodule MetadataWeb.VncProxyPlug do
  @moduledoc """
  Plug that intercepts `GET /vnc/ws/:token` WebSocket upgrade requests and
  proxies them to the VNC TCP port on the corresponding hypervisor.

  The token is looked up in `Metadata.VncSessions`.  If found, the connection
  is upgraded to a WebSocket handled by `MetadataWeb.VncProxyHandler` which
  bridges frames to the hypervisor's VNC port via SSH.  If the token is not
  found, a 404 is returned.

  This plug must be placed in the endpoint pipeline before the router.
  """

  import Plug.Conn

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_info: ["vnc", "ws", token]} = conn, _opts) do
    case Metadata.VncSessions.get(token) do
      {:ok, hypervisor, vnc_port} ->
        conn
        |> upgrade_adapter(:websocket, {MetadataWeb.VncProxyHandler, {hypervisor, vnc_port}, []})
        |> halt()

      :error ->
        conn
        |> send_resp(404, "VNC session not found or expired")
        |> halt()
    end
  end

  def call(conn, _opts), do: conn

end
