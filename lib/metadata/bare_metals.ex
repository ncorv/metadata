defmodule Metadata.BareMetals do
  @moduledoc "Context module for BareMetal CRUD operations."

  alias Metadata.Repo
  alias Metadata.Models.BareMetal

  @spec list_bare_metals() :: [BareMetal.t()]
  def list_bare_metals do
    Repo.all(BareMetal)
  end

  @spec get_bare_metal(String.t()) :: BareMetal.t() | nil
  def get_bare_metal(mac) do
    mac
    |> BareMetal.do_normalize_mac()
    |> then(&Repo.get(BareMetal, &1))
  end

  @spec get_bare_metal!(String.t()) :: BareMetal.t()
  def get_bare_metal!(mac) do
    mac
    |> BareMetal.do_normalize_mac()
    |> then(&Repo.get!(BareMetal, &1))
  end

  @spec create_bare_metal(map()) :: {:ok, BareMetal.t()} | {:error, Ecto.Changeset.t()}
  def create_bare_metal(attrs) do
    result =
      %BareMetal{}
      |> BareMetal.create_changeset(attrs)
      |> Repo.insert()

    with {:ok, bare_metal} <- result do
      broadcast(:bare_metal_created, bare_metal)
      {:ok, bare_metal}
    end
  end

  @spec update_bare_metal(BareMetal.t(), map()) :: {:ok, BareMetal.t()} | {:error, Ecto.Changeset.t()}
  def update_bare_metal(%BareMetal{} = bare_metal, attrs) do
    result =
      bare_metal
      |> BareMetal.update_changeset(attrs)
      |> Repo.update()

    with {:ok, bare_metal} <- result do
      broadcast(:bare_metal_updated, bare_metal)
      {:ok, bare_metal}
    end
  end

  @spec delete_bare_metal(BareMetal.t()) :: {:ok, BareMetal.t()} | {:error, Ecto.Changeset.t()}
  def delete_bare_metal(%BareMetal{} = bare_metal) do
    result = Repo.delete(bare_metal)

    with {:ok, bare_metal} <- result do
      broadcast(:bare_metal_deleted, bare_metal)
      {:ok, bare_metal}
    end
  end

  @spec change_bare_metal(BareMetal.t(), map()) :: Ecto.Changeset.t()
  def change_bare_metal(%BareMetal{} = bare_metal, attrs \\ %{}) do
    BareMetal.update_changeset(bare_metal, attrs)
  end

  # ---------------------------------------------------------------------------
  # PubSub
  # ---------------------------------------------------------------------------

  defp broadcast(event, bare_metal) do
    Phoenix.PubSub.broadcast(Metadata.PubSub, "bare_metals", {event, bare_metal})
    Phoenix.PubSub.broadcast(Metadata.PubSub, "bare_metal:#{bare_metal.mac}", {event, bare_metal})
  end
end
