defmodule Metadata.Models.Swap do
  use Ecto.Schema
  import Ecto.Changeset

  schema "swap_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :filename, :string
    field :size, :string
    field :maxsize, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:filename, :size, :maxsize])
  end
end
