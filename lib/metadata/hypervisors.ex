defmodule Metadata.Hypervisors do
  @moduledoc "Context module for Hypervisor CRUD operations."

  alias Metadata.Repo
  alias Metadata.Models.Hypervisor

  @spec list_hypervisors() :: [Hypervisor.t()]
  def list_hypervisors do
    Repo.all(Hypervisor)
  end

  @spec get_hypervisor(String.t()) :: Hypervisor.t() | nil
  def get_hypervisor(mac) do
    mac
    |> Hypervisor.do_normalize_mac()
    |> then(&Repo.get(Hypervisor, &1))
  end

  @spec get_hypervisor!(String.t()) :: Hypervisor.t()
  def get_hypervisor!(mac) do
    mac
    |> Hypervisor.do_normalize_mac()
    |> then(&Repo.get!(Hypervisor, &1))
  end

  @spec create_hypervisor(map()) :: {:ok, Hypervisor.t()} | {:error, Ecto.Changeset.t()}
  def create_hypervisor(attrs) do
    result =
      %Hypervisor{}
      |> Hypervisor.create_changeset(attrs)
      |> Repo.insert()

    with {:ok, hypervisor} <- result do
      broadcast(:hypervisor_created, hypervisor)
      {:ok, hypervisor}
    end
  end

  @spec update_hypervisor(Hypervisor.t(), map()) :: {:ok, Hypervisor.t()} | {:error, Ecto.Changeset.t()}
  def update_hypervisor(%Hypervisor{} = hypervisor, attrs) do
    result =
      hypervisor
      |> Hypervisor.update_changeset(attrs)
      |> Repo.update()

    with {:ok, hypervisor} <- result do
      broadcast(:hypervisor_updated, hypervisor)
      {:ok, hypervisor}
    end
  end

  @spec delete_hypervisor(Hypervisor.t()) :: {:ok, Hypervisor.t()} | {:error, Ecto.Changeset.t()}
  def delete_hypervisor(%Hypervisor{} = hypervisor) do
    result = Repo.delete(hypervisor)

    with {:ok, hypervisor} <- result do
      broadcast(:hypervisor_deleted, hypervisor)
      {:ok, hypervisor}
    end
  end

  @spec change_hypervisor(Hypervisor.t(), map()) :: Ecto.Changeset.t()
  def change_hypervisor(%Hypervisor{} = hypervisor, attrs \\ %{}) do
    Hypervisor.update_changeset(hypervisor, attrs)
  end

  # ---------------------------------------------------------------------------
  # PubSub
  # ---------------------------------------------------------------------------

  defp broadcast(event, hypervisor) do
    Phoenix.PubSub.broadcast(Metadata.PubSub, "hypervisors", {event, hypervisor})
    Phoenix.PubSub.broadcast(Metadata.PubSub, "hypervisor:#{hypervisor.mac}", {event, hypervisor})
  end
end
