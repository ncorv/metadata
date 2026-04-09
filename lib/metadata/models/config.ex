defmodule Metadata.Models.Config do
  use Ecto.Schema
  import Ecto.Changeset

  alias Metadata.Models.{
    User, Group, SSH, Chpasswd, WriteFile, PhoneHome, PowerState,
    Growpart, ResolvConf, NTP, Apt, DiskSetup, FsSetup, MountEntry, Swap,
    Instance
  }

  @type t() :: %__MODULE__{mac: String.t() | nil}

  @primary_key {:mac, :string, autogenerate: false}
  schema "configs" do
    # system
    field :hostname, :string
    field :fqdn, :string
    field :locale, :string
    field :timezone, :string
    field :manage_etc_hosts, :boolean
    field :manage_resolv_conf, :boolean
    field :final_message, :string

    # passwords
    field :ssh_pwauth, :boolean, default: false
    field :password, :string

    # packages
    field :packages, {:array, :string}, default: []
    field :package_update, :boolean
    field :package_upgrade, :boolean
    field :package_reboot_if_required, :boolean

    # execution
    field :runcmd, {:array, :string}, default: []
    field :bootcmd, {:array, :string}, default: []

    # storage helpers
    field :device_aliases, :map, default: %{}
    field :mount_default_fields, {:array, :string}, default: []

    # has_many, ordered by position
    has_many :users, User, foreign_key: :config_mac, references: :mac, on_replace: :delete, preload_order: [asc: :position]
    has_many :groups, Group, foreign_key: :config_mac, references: :mac, on_replace: :delete, preload_order: [asc: :position]
    has_many :write_files, WriteFile, foreign_key: :config_mac, references: :mac, on_replace: :delete, preload_order: [asc: :position]
    has_many :disk_setups, DiskSetup, foreign_key: :config_mac, references: :mac, on_replace: :delete, preload_order: [asc: :position]
    has_many :fs_setups, FsSetup, foreign_key: :config_mac, references: :mac, on_replace: :delete, preload_order: [asc: :position]
    has_many :mount_entries, MountEntry, foreign_key: :config_mac, references: :mac, on_replace: :delete, preload_order: [asc: :position]

    # has_one
    has_one :ssh, SSH, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :chpasswd, Chpasswd, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :phone_home, PhoneHome, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :power_state, PowerState, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :growpart, Growpart, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :resolv_conf, ResolvConf, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :ntp, NTP, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :apt, Apt, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :swap, Swap, foreign_key: :config_mac, references: :mac, on_replace: :update
    has_one :instance, Instance, foreign_key: :config_mac, references: :mac, on_replace: :update

    timestamps(type: :utc_datetime)
  end

  @required_fields [:mac]
  @optional_fields [
    :hostname, :fqdn, :locale, :timezone, :manage_etc_hosts, :manage_resolv_conf,
    :final_message, :ssh_pwauth, :password, :packages, :package_update,
    :package_upgrade, :package_reboot_if_required, :runcmd, :bootcmd,
    :device_aliases, :mount_default_fields
  ]

  def changeset(config, attrs) do
    config
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_mac()
    |> normalize_mac()
    |> cast_assoc(:users)
    |> cast_assoc(:groups)
    |> cast_assoc(:write_files)
    |> cast_assoc(:disk_setups)
    |> cast_assoc(:fs_setups)
    |> cast_assoc(:mount_entries)
    |> cast_assoc(:ssh)
    |> cast_assoc(:chpasswd)
    |> cast_assoc(:phone_home)
    |> cast_assoc(:power_state)
    |> cast_assoc(:growpart)
    |> cast_assoc(:resolv_conf)
    |> cast_assoc(:ntp)
    |> cast_assoc(:apt)
    |> cast_assoc(:swap)
    |> cast_assoc(:instance)
    |> unique_constraint(:mac, name: :configs_pkey)
  end

  def normalize_mac(changeset) do
    case get_change(changeset, :mac) do
      nil -> changeset
      mac -> put_change(changeset, :mac, do_normalize_mac(mac))
    end
  end

  def do_normalize_mac(mac) do
    mac
    |> String.downcase()
    |> String.replace(~r/[:\-.]/, "")
  end

  defp validate_mac(changeset) do
    validate_change(changeset, :mac, fn :mac, mac ->
      normalized = do_normalize_mac(mac)
      if Regex.match?(~r/^[0-9a-f]{12}$/, normalized) do
        []
      else
        [mac: "must be a valid 12-hex-digit MAC address"]
      end
    end)
  end
end
