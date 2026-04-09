defmodule Metadata.HardwareComponents do
  @moduledoc """
  Context for managing hardware components discovered via Redfish crawling.

  Components are scoped to a bare metal host by MAC address. Crawl results
  are upserted by `odata_id` so repeated crawls are idempotent.
  """

  import Ecto.Query

  alias Metadata.Repo
  alias Metadata.Models.HardwareComponent

  @spec list_for_mac(String.t()) :: [HardwareComponent.t()]
  def list_for_mac(mac) do
    HardwareComponent
    |> where([c], c.bare_metal_mac == ^mac)
    |> order_by([c], [c.component_type, c.name])
    |> Repo.all()
  end

  @spec upsert_component(map()) :: {:ok, HardwareComponent.t()} | {:error, Ecto.Changeset.t()}
  def upsert_component(attrs) do
    %HardwareComponent{}
    |> HardwareComponent.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: [:bare_metal_mac, :odata_id]
    )
  end

  @spec delete_for_mac(String.t()) :: {integer(), nil | [term()]}
  def delete_for_mac(mac) do
    HardwareComponent
    |> where([c], c.bare_metal_mac == ^mac)
    |> Repo.delete_all()
  end
end
