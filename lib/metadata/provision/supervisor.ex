defmodule Metadata.Provision.Supervisor do
  @moduledoc """
  Supervises per-MAC provision tracker processes.

  Children:

    * `Registry` : lookup trackers by normalized MAC
    * `DynamicSupervisor` : houses transient Tracker workers

  Strategy is `:rest_for_one` so that if the Registry crashes the
  DynamicSupervisor (and all its trackers) restarts too . a Registry
  crash invalidates all `:via` registrations.
  """

  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    children = [
      {Registry, keys: :unique, name: Metadata.Provision.Registry},
      {DynamicSupervisor, name: Metadata.Provision.TrackerSupervisor, strategy: :one_for_one}
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end
end
