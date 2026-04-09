defmodule Metadata.Repo.Migrations.CreateBareMetals do
  use Ecto.Migration

  def change do
    create table(:bare_metals, primary_key: false) do
      add :mac, :string, primary_key: true, null: false
      add :hostname, :string
      add :redfish_endpoint, :string
      add :ipmi_host, :string
      add :bmc_username, :string
      add :bmc_password, :binary

      timestamps(type: :utc_datetime)
    end
  end
end
