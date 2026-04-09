defmodule Metadata.Configs do
  @moduledoc "Context module for Config CRUD with full association preloading."

  alias Metadata.Repo
  alias Metadata.Models.Config

  @preloads [
    :users, :groups, :ssh, :chpasswd, :write_files,
    :phone_home, :power_state, :growpart, :resolv_conf,
    :ntp, :apt, :disk_setups, :fs_setups, :mount_entries, :swap, :instance
  ]

  @spec get_config(String.t()) :: Config.t() | nil
  def get_config(mac) do
    mac
    |> Config.do_normalize_mac()
    |> then(&Repo.get(Config, &1))
    |> maybe_preload()
  end

  @spec create_config(map()) :: {:ok, Config.t()} | {:error, Ecto.Changeset.t()}
  def create_config(attrs) do
    result =
      %Config{}
      |> Config.changeset(attrs)
      |> Repo.insert()
      |> maybe_preload_result()

    with {:ok, config} <- result do
      broadcast_change(:config_created, config)
      {:ok, config}
    end
  end

  @spec update_config(Config.t(), map()) :: {:ok, Config.t()} | {:error, Ecto.Changeset.t()}
  def update_config(%Config{} = config, attrs) do
    result =
      config
      |> Repo.preload(@preloads)
      |> Config.changeset(attrs)
      |> Repo.update()
      |> maybe_preload_result()

    with {:ok, config} <- result do
      broadcast_change(:config_updated, config)
      {:ok, config}
    end
  end

  @spec delete_config(Config.t()) :: {:ok, Config.t()} | {:error, Ecto.Changeset.t()}
  def delete_config(%Config{} = config) do
    result = Repo.delete(config)

    with {:ok, config} <- result do
      broadcast_change(:config_deleted, config)
      {:ok, config}
    end
  end

  @spec list_configs() :: [Config.t()]
  def list_configs do
    Config
    |> Repo.all()
    |> Repo.preload(@preloads)
  end

  defp maybe_preload(nil), do: nil
  defp maybe_preload(config), do: Repo.preload(config, @preloads)

  defp maybe_preload_result({:ok, config}), do: {:ok, Repo.preload(config, @preloads)}
  defp maybe_preload_result(error), do: error

  defp broadcast_change(event, config) do
    Phoenix.PubSub.broadcast(Metadata.PubSub, "configs", {event, config})
    Phoenix.PubSub.broadcast(Metadata.PubSub, "config:#{config.mac}", {event, config})
  end
end
