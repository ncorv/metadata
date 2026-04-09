defmodule Metadata.Models.FsSetup do
  use Ecto.Schema
  import Ecto.Changeset

  schema "fs_setups" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :position, :integer, default: 0
    field :label, :string
    field :filesystem, :string
    field :device, :string
    field :partition, :string
    field :overwrite, :boolean, default: false
    field :replace_fs, :string
    field :extra_opts, {:array, :string}, default: []
    field :cmd, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:label, :filesystem, :device, :partition, :overwrite, :replace_fs, :extra_opts, :cmd, :position])
  end
end
