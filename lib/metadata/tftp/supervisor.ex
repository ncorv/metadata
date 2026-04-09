defmodule Metadata.TFTP.Supervisor do
  @moduledoc "Supervises the TFTP listener, history, and per-transfer session processes."

  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    children = [
      {Metadata.History, name: Metadata.TFTP.History, max: 100},
      Metadata.TFTP.Server,
      {DynamicSupervisor, name: Metadata.TFTP.SessionSupervisor, strategy: :one_for_one}
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end
end
