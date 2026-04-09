defmodule Metadata.Repo.Migrations.SolidifyCloudInitSchema do
  use Ecto.Migration

  def up do
    # drop all autoinstall-era tables
    drop_if_exists table(:apt_preferences)
    drop_if_exists table(:apt_configs)
    drop_if_exists table(:snaps)
    drop_if_exists table(:zdevs)
    drop_if_exists table(:keyboards)
    drop_if_exists table(:disks)
    drop_if_exists table(:storages)
    drop_if_exists table(:refresh_installers)
    drop_if_exists table(:sources)
    drop_if_exists table(:active_directories)
    drop_if_exists table(:codecs)
    drop_if_exists table(:drivers)
    drop_if_exists table(:oem_configs)
    drop_if_exists table(:kernels)
    drop_if_exists table(:kernel_crash_dumps)
    drop_if_exists table(:ubuntu_pro_configs)
    drop_if_exists table(:ubuntu_advantage_configs)
    drop_if_exists table(:identities)
    drop_if_exists table(:ssh_configs)
    drop_if_exists table(:ubuntu_installs)
    drop_if_exists table(:configs)

    # cloud-init base config, keyed by mac
    create table(:configs, primary_key: false) do
      add :mac, :string, primary_key: true

      # system
      add :hostname, :string
      add :fqdn, :string
      add :locale, :string
      add :timezone, :string
      add :manage_etc_hosts, :boolean
      add :manage_resolv_conf, :boolean
      add :final_message, :text

      # passwords
      add :ssh_pwauth, :boolean, default: false
      add :password, :text

      # packages
      add :packages, {:array, :string}, default: []
      add :package_update, :boolean
      add :package_upgrade, :boolean
      add :package_reboot_if_required, :boolean

      # execution
      add :runcmd, {:array, :string}, default: []
      add :bootcmd, {:array, :string}, default: []

      # storage helpers
      add :device_aliases, :map, default: %{}
      add :mount_default_fields, {:array, :string}, default: []

      timestamps(type: :utc_datetime)
    end

    # cloud-init users array, each user is a row
    create table(:users) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :position, :integer, default: 0

      add :name, :string, null: false
      add :gecos, :string
      add :homedir, :string
      add :shell, :string
      add :uid, :integer
      add :primary_group, :string
      add :groups, {:array, :string}, default: []
      add :lock_passwd, :boolean, default: true
      add :passwd, :text
      add :hashed_passwd, :text
      add :plain_text_passwd, :text
      add :no_create_home, :boolean
      add :no_log_init, :boolean
      add :no_user_group, :boolean
      add :system, :boolean
      add :selinux_user, :string
      add :ssh_authorized_keys, {:array, :text}, default: []
      add :ssh_import_id, {:array, :string}, default: []
      add :ssh_redirect_user, :boolean
      add :sudo, :text
      add :doas, {:array, :string}, default: []
      add :snapuser, :string
      add :expiredate, :string
      add :inactive, :string
      add :create_groups, :boolean, default: true

      timestamps(type: :utc_datetime)
    end

    create index(:users, [:config_mac])

    # cloud-init groups
    create table(:groups) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :position, :integer, default: 0

      add :name, :string, null: false
      add :members, {:array, :string}, default: []

      timestamps(type: :utc_datetime)
    end

    create index(:groups, [:config_mac])

    # top-level ssh key, console output settings
    create table(:ssh_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :emit_keys_to_console, :boolean, default: true
      add :ssh_key_console_blacklist, {:array, :string}, default: []
      add :ssh_fp_console_blacklist, {:array, :string}, default: []

      timestamps(type: :utc_datetime)
    end

    create unique_index(:ssh_configs, [:config_mac])

    # chpasswd module
    create table(:chpasswd_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :expire, :boolean, default: true
      add :users, {:array, :map}, default: []

      timestamps(type: :utc_datetime)
    end

    create unique_index(:chpasswd_configs, [:config_mac])

    # write_files entries, covers both write_files and write_files_deferred
    create table(:write_files) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :position, :integer, default: 0

      add :path, :string, null: false
      add :content, :text
      add :owner, :string, default: "root:root"
      add :permissions, :string, default: "0644"
      add :encoding, :string, default: "text/plain"
      add :append, :boolean, default: false
      add :defer, :boolean, default: false

      timestamps(type: :utc_datetime)
    end

    create index(:write_files, [:config_mac])

    # phone_home module
    create table(:phone_home_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :url, :string, null: false
      add :post, :text, default: "all"
      add :tries, :integer, default: 10

      timestamps(type: :utc_datetime)
    end

    create unique_index(:phone_home_configs, [:config_mac])

    # power_state module
    create table(:power_state_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :delay, :string, default: "now"
      add :mode, :string, null: false
      add :message, :text
      add :timeout, :integer, default: 30
      add :condition, :text

      timestamps(type: :utc_datetime)
    end

    create unique_index(:power_state_configs, [:config_mac])

    # growpart module
    create table(:growpart_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :mode, :string, default: "auto"
      add :devices, {:array, :string}, default: ["/"]
      add :ignore_growroot_disabled, :boolean, default: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:growpart_configs, [:config_mac])

    # resolv_conf module
    create table(:resolv_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :nameservers, {:array, :string}, default: []
      add :searchdomains, {:array, :string}, default: []
      add :domain, :string
      add :options, :map, default: %{}

      timestamps(type: :utc_datetime)
    end

    create unique_index(:resolv_configs, [:config_mac])

    # ntp module
    create table(:ntp_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :enabled, :boolean, default: true
      add :ntp_client, :string
      add :pools, {:array, :string}, default: []
      add :servers, {:array, :string}, default: []
      add :peers, {:array, :string}, default: []
      add :allow, {:array, :string}, default: []

      timestamps(type: :utc_datetime)
    end

    create unique_index(:ntp_configs, [:config_mac])

    # apt module, complex nested fields stored as jsonb
    create table(:apt_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :preserve_sources_list, :boolean
      add :disable_suites, {:array, :string}, default: []
      add :primary, :map
      add :security, :map
      add :add_apt_repo_match, :string
      add :debconf_selections, :map
      add :sources_list, :text
      add :conf, :text
      add :http_proxy, :string
      add :https_proxy, :string
      add :ftp_proxy, :string
      add :sources, :map

      timestamps(type: :utc_datetime)
    end

    create unique_index(:apt_configs, [:config_mac])

    # disk_setup entries, keyed by device path
    create table(:disk_setups) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :position, :integer, default: 0

      add :device, :string, null: false
      add :table_type, :string, default: "mbr"
      add :layout, :map
      add :overwrite, :boolean, default: false

      timestamps(type: :utc_datetime)
    end

    create index(:disk_setups, [:config_mac])

    # fs_setup entries
    create table(:fs_setups) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :position, :integer, default: 0

      add :label, :string
      add :filesystem, :string
      add :device, :string
      add :partition, :string
      add :overwrite, :boolean, default: false
      add :replace_fs, :string
      add :extra_opts, {:array, :string}, default: []
      add :cmd, :string

      timestamps(type: :utc_datetime)
    end

    create index(:fs_setups, [:config_mac])

    # mount entries, fstab-style
    create table(:mount_entries) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :position, :integer, default: 0

      add :device, :string, null: false
      add :mountpoint, :string
      add :filesystem, :string
      add :options, :string
      add :dump, :string, default: "0"
      add :passno, :string, default: "0"

      timestamps(type: :utc_datetime)
    end

    create index(:mount_entries, [:config_mac])

    # swap config
    create table(:swap_configs) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false

      add :filename, :string
      add :size, :string
      add :maxsize, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:swap_configs, [:config_mac])

    # provisioning instance, tracks what image to deploy and whether its done
    create table(:instances) do
      add :config_mac, references(:configs, column: :mac, type: :string, on_delete: :delete_all), null: false
      add :ubuntu_version, :string, null: false
      add :image_url, :string, null: false
      add :provisioned, :boolean, default: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:instances, [:config_mac])
  end

  def down do
    drop_if_exists table(:instances)
    drop_if_exists table(:swap_configs)
    drop_if_exists table(:mount_entries)
    drop_if_exists table(:fs_setups)
    drop_if_exists table(:disk_setups)
    drop_if_exists table(:apt_configs)
    drop_if_exists table(:ntp_configs)
    drop_if_exists table(:resolv_configs)
    drop_if_exists table(:growpart_configs)
    drop_if_exists table(:power_state_configs)
    drop_if_exists table(:phone_home_configs)
    drop_if_exists table(:write_files)
    drop_if_exists table(:chpasswd_configs)
    drop_if_exists table(:ssh_configs)
    drop_if_exists table(:groups)
    drop_if_exists table(:users)
    drop_if_exists table(:configs)
  end
end
