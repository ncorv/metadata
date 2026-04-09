defmodule Metadata.Models.Group do
  use Ecto.Schema
  import Ecto.Changeset

  schema "groups" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :position, :integer, default: 0
    field :name, :string
    field :members, {:array, :string}, default: []

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:name, :members, :position])
    |> validate_required([:name])
  end
end
