defmodule Metadata.Repo.Migrations.CreateUbuntuInstalls do
  use Ecto.Migration

  def change do
    create table(:ubuntu_installs) do
      add :config_mac,     references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :ubuntu_version, :string, null: false   # "22.04" | "24.04"
      add :image_url,      :string, null: false   # cloud image URL to wget + dd

      timestamps(type: :utc_datetime)
    end

    create unique_index(:ubuntu_installs, [:config_mac])
  end
end
