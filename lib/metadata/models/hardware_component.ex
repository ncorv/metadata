defmodule Metadata.Models.HardwareComponent do
  @moduledoc """
  Ecto schema for hardware components discovered via Redfish crawling.

  Each component is linked to a bare metal host via `bare_metal_mac` and
  identified by its Redfish `@odata.id` path. The `component_type` enum
  classifies the component category; `raw_data` holds the full JSON map
  from Redfish for ad-hoc inspection.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t() :: %__MODULE__{
          id: integer() | nil,
          bare_metal_mac: String.t() | nil,
          component_type: atom() | nil,
          name: String.t() | nil,
          manufacturer: String.t() | nil,
          model: String.t() | nil,
          serial_number: String.t() | nil,
          odata_id: String.t() | nil,
          odata_type: String.t() | nil,
          raw_data: map() | nil,
          inserted_at: NaiveDateTime.t() | nil,
          updated_at: NaiveDateTime.t() | nil
        }

  schema "hardware_components" do
    field :bare_metal_mac, :string
    field :component_type, Ecto.Enum, values: [:cpu, :memory, :hard_disk, :power_supply, :pci_device, :network_device]
    field :name, :string
    field :manufacturer, :string
    field :model, :string
    field :serial_number, :string
    field :odata_id, :string
    field :odata_type, :string
    field :raw_data, :map

    timestamps()
  end

  @required_fields [:bare_metal_mac, :component_type]
  @optional_fields [:name, :manufacturer, :model, :serial_number, :odata_id, :odata_type, :raw_data]

  @doc "Changeset for upserting a hardware component."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = component, attrs) do
    component
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_inclusion(:component_type, Ecto.Enum.values(__MODULE__, :component_type))
  end
end
