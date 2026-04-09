defmodule Metadata.Models.Growpart do
  use Ecto.Schema
  import Ecto.Changeset

  schema "growpart_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :mode, :string, default: "auto"
    field :devices, {:array, :string}, default: ["/"]
    field :ignore_growroot_disabled, :boolean, default: false

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:mode, :devices, :ignore_growroot_disabled])
    |> validate_inclusion(:mode, ~w(auto growpart gpart off))
  end
end
