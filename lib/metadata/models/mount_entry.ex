defmodule Metadata.Models.MountEntry do
  use Ecto.Schema
  import Ecto.Changeset

  schema "mount_entries" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :position, :integer, default: 0
    field :device, :string
    field :mountpoint, :string
    field :filesystem, :string
    field :options, :string
    field :dump, :string, default: "0"
    field :passno, :string, default: "0"

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:device, :mountpoint, :filesystem, :options, :dump, :passno, :position])
    |> validate_required([:device])
  end
end
