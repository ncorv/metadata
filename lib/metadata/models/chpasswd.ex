defmodule Metadata.Models.Chpasswd do
  use Ecto.Schema
  import Ecto.Changeset

  schema "chpasswd_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :expire, :boolean, default: true
    field :users, {:array, :map}, default: []

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:expire, :users])
  end
end
