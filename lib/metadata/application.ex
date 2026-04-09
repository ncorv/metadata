defmodule Metadata.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # ETS table for short-lived VNC proxy tokens; must exist before any
    # LiveView or WebSocket handler tries to put/get session entries.
    :ok = Metadata.VncSessions.init()
    :ok = Metadata.BmcVncSessions.init()

    children = [
      Metadata.Repo,
      {Phoenix.PubSub, name: Metadata.PubSub},
      Metadata.Provision.Supervisor,
      {Metadata.History, name: Metadata.HTTP.History, max: 100},
      MetadataWeb.Endpoint,
      Metadata.DHCP.Supervisor,
      Metadata.TFTP.Supervisor
    ]

    opts = [strategy: :one_for_one, name: Metadata.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
