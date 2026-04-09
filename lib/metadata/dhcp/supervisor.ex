defmodule Metadata.DHCP.Supervisor do
  @moduledoc "Supervises the DHCP listener, session registry, history, and per-handshake session processes."

  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    children = [
      {Registry, keys: :unique, name: Metadata.DHCP.Registry},
      {Metadata.History, name: Metadata.DHCP.History, max: 100},
      {DynamicSupervisor, name: Metadata.DHCP.SessionSupervisor, strategy: :one_for_one},
      Metadata.DHCP.Server
    ]

    Supervisor.init(children, strategy: :one_for_all)
  end
end
