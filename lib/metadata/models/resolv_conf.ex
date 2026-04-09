defmodule Metadata.Models.ResolvConf do
  use Ecto.Schema
  import Ecto.Changeset

  schema "resolv_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :nameservers, {:array, :string}, default: []
    field :searchdomains, {:array, :string}, default: []
    field :domain, :string
    field :options, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:nameservers, :searchdomains, :domain, :options])
  end
end
