defmodule Metadata.Repo.Migrations.CreateConfigs do
  use Ecto.Migration

  def change do
    create table(:configs, primary_key: false) do
      add :mac, :string, primary_key: true, null: false
      add :version, :integer, null: false, default: 1

      add :locale, :string
      add :timezone, :string
      add :updates, :string
      add :shutdown, :string
      add :proxy, :string
      add :debconf_selections, :text

      add :packages, {:array, :string}, default: []
      add :late_commands, {:array, :string}, default: []
      add :early_commands, {:array, :string}, default: []
      add :error_commands, {:array, :string}, default: []
      add :interactive_sections, {:array, :string}, default: []

      add :identity, :map
      add :ssh, :map
      add :keyboard, :map
      add :storage, :map
      add :refresh_installer, :map
      add :source, :map
      add :active_directory, :map
      add :codecs, :map
      add :drivers, :map
      add :oem, :map
      add :snaps, {:array, :map}, default: []

      add :network, :map

      timestamps(type: :utc_datetime)
    end
  end
end
