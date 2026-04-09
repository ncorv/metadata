defmodule Metadata.Models.User do
  use Ecto.Schema
  import Ecto.Changeset

  schema "users" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :position, :integer, default: 0

    field :name, :string
    field :gecos, :string
    field :homedir, :string
    field :shell, :string
    field :uid, :integer
    field :primary_group, :string
    field :groups, {:array, :string}, default: []
    field :lock_passwd, :boolean, default: true
    field :passwd, :string
    field :hashed_passwd, :string
    field :plain_text_passwd, :string
    field :no_create_home, :boolean
    field :no_log_init, :boolean
    field :no_user_group, :boolean
    field :system, :boolean
    field :selinux_user, :string
    field :ssh_authorized_keys, {:array, :string}, default: []
    field :ssh_import_id, {:array, :string}, default: []
    field :ssh_redirect_user, :boolean
    field :sudo, :string
    field :doas, {:array, :string}, default: []
    field :snapuser, :string
    field :expiredate, :string
    field :inactive, :string
    field :create_groups, :boolean, default: true

    timestamps(type: :utc_datetime)
  end

  @required [:name]
  @optional [
    :position, :gecos, :homedir, :shell, :uid, :primary_group, :groups,
    :lock_passwd, :passwd, :hashed_passwd, :plain_text_passwd,
    :no_create_home, :no_log_init, :no_user_group, :system, :selinux_user,
    :ssh_authorized_keys, :ssh_import_id, :ssh_redirect_user, :sudo,
    :doas, :snapuser, :expiredate, :inactive, :create_groups
  ]

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, @required ++ @optional)
    |> validate_required(@required)
  end
end
