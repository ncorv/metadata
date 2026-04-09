defmodule Metadata.Repo.Migrations.NormalizeSchema do
  use Ecto.Migration

  def change do
    alter table(:configs) do
      remove :identity, :map
      remove :ssh, :map
      remove :keyboard, :map
      remove :storage, :map
      remove :refresh_installer, :map
      remove :source, :map
      remove :active_directory, :map
      remove :codecs, :map
      remove :drivers, :map
      remove :oem, :map
      remove :kernel, :map
      remove :kernel_crash_dumps, :map
      remove :ubuntu_pro, :map
      remove :ubuntu_advantage, :map
      remove :apt, :map
      remove :snaps, {:array, :map}, default: []
      remove :zdevs, {:array, :map}, default: []
    end

    create table(:identities) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :hostname, :string
      add :password, :text
      add :username, :string
      add :realname, :string
      add :groups, :map
      timestamps(type: :utc_datetime)
    end

    create unique_index(:identities, [:config_mac])

    create table(:ssh_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :install_server, :boolean
      add :allow_pw, :boolean
      add :authorized_keys, {:array, :text}, default: []
      timestamps(type: :utc_datetime)
    end

    create unique_index(:ssh_configs, [:config_mac])

    create table(:keyboards) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :layout, :string
      add :variant, :string
      add :toggle, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:keyboards, [:config_mac])

    create table(:storages) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :layout, :map
      add :grub, :map
      timestamps(type: :utc_datetime)
    end

    create unique_index(:storages, [:config_mac])

    create table(:disks) do
      add :storage_id, references(:storages, on_delete: :delete_all), null: false
      add :position, :integer, null: false, default: 0
      add :disk_id, :string
      add :type, :string
      add :ptable, :string
      add :wipe, :string
      add :preserve, :boolean
      add :name, :string
      add :grub_device, :boolean
      add :device, :string
      add :flag, :string
      add :size, :string
      add :fstype, :string
      add :volume, :string
      add :path, :string
      add :match, :map
      timestamps(type: :utc_datetime)
    end

    create index(:disks, [:storage_id])

    create table(:refresh_installers) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :update, :boolean
      add :channel, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:refresh_installers, [:config_mac])

    create table(:sources) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :search_drivers, :boolean
      add :source_id, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:sources, [:config_mac])

    create table(:active_directories) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :admin_name, :string
      add :domain_name, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:active_directories, [:config_mac])

    create table(:codecs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :install, :boolean
      timestamps(type: :utc_datetime)
    end

    create unique_index(:codecs, [:config_mac])

    create table(:drivers) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :install, :boolean
      timestamps(type: :utc_datetime)
    end

    create unique_index(:drivers, [:config_mac])

    create table(:oem_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :install, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:oem_configs, [:config_mac])

    create table(:kernels) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :package, :string
      add :flavor, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:kernels, [:config_mac])

    create table(:kernel_crash_dumps) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :enabled, :boolean
      timestamps(type: :utc_datetime)
    end

    create unique_index(:kernel_crash_dumps, [:config_mac])

    create table(:ubuntu_pro_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :token, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:ubuntu_pro_configs, [:config_mac])

    create table(:ubuntu_advantage_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :token, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:ubuntu_advantage_configs, [:config_mac])

    create table(:apt_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :preserve_sources_list, :boolean
      add :primary, {:array, :string}, default: []
      add :geoip, :boolean
      add :sources, :map
      add :mirror_selection, :map
      add :disable_components, {:array, :string}, default: []
      add :fallback, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:apt_configs, [:config_mac])

    create table(:apt_preferences) do
      add :apt_config_id, references(:apt_configs, on_delete: :delete_all), null: false
      add :position, :integer, null: false, default: 0
      add :package, :string
      add :pin, :string
      add :pin_priority, :integer
      timestamps(type: :utc_datetime)
    end

    create index(:apt_preferences, [:apt_config_id])

    create table(:snaps) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :position, :integer, null: false, default: 0
      add :name, :string
      add :channel, :string
      add :classic, :boolean
      timestamps(type: :utc_datetime)
    end

    create index(:snaps, [:config_mac])

    create table(:zdevs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :position, :integer, null: false, default: 0
      add :zdev_id, :string
      add :enabled, :boolean
      timestamps(type: :utc_datetime)
    end

    create index(:zdevs, [:config_mac])
  end
end
