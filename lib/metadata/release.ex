defmodule Metadata.Release do
  @moduledoc """
  Tasks that can be run via `bin/metadata eval` in production releases.
  Used by docker-entrypoint.sh to run migrations before starting.
  """

  @app :metadata

  @spec migrate() :: any()
  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  @spec rollback(atom(), non_neg_integer()) :: any()
  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    Application.load(@app)
  end
end
