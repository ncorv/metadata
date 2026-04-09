defmodule Metadata.Repo.Migrations.CreateHardwareComponents do
  use Ecto.Migration

  def change do
    create table(:hardware_components) do
      add :bare_metal_mac, :string, null: false
      add :component_type, :string, null: false
      add :name, :string
      add :manufacturer, :string
      add :model, :string
      add :serial_number, :string
      add :odata_id, :string
      add :odata_type, :string
      add :raw_data, :map

      timestamps()
    end

    create index(:hardware_components, [:bare_metal_mac])
    create index(:hardware_components, [:bare_metal_mac, :odata_id], unique: true)
  end
end
