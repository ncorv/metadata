defmodule MetadataWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :metadata

  @session_options [
    store: :cookie,
    key: "_metadata_key",
    signing_salt: "metadata_session_salt",
    same_site: "Lax"
  ]

  socket "/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session_options]]

  plug Plug.Static,
    at: "/",
    from: :metadata,
    gzip: false,
    only: MetadataWeb.static_paths()

  # Serve noVNC assets at /novnc/** ... separate plug so the path is guaranteed
  # at runtime regardless of when the main static plug was compiled.
  plug Plug.Static,
    at: "/novnc",
    from: {:metadata, "priv/static/novnc"},
    gzip: false

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Jason

  plug Plug.MethodOverride
  plug Plug.Head

  plug Plug.Session, @session_options

  # Must come before the router so WebSocket upgrade requests to /vnc/ws/:token
  # are handled here rather than falling through to a 404 route.
  plug MetadataWeb.VncProxyPlug
  plug MetadataWeb.BmcVncProxyPlug

  plug MetadataWeb.Router
end
