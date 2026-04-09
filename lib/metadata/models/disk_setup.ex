defmodule Metadata.Models.DiskSetup do
  use Ecto.Schema
  import Ecto.Changeset

  schema "disk_setups" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :position, :integer, default: 0
    field :device, :string
    field :table_type, :string, default: "mbr"
    field :layout, :map
    field :overwrite, :boolean, default: false

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:device, :table_type, :layout, :overwrite, :position])
    |> validate_required([:device])
    |> validate_inclusion(:table_type, ~w(mbr gpt))
  end
end
