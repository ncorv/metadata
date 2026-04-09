defmodule Metadata.Models.PhoneHome do
  use Ecto.Schema
  import Ecto.Changeset

  schema "phone_home_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :url, :string
    field :post, :string, default: "all"
    field :tries, :integer, default: 10

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:url, :post, :tries])
    |> validate_required([:url])
  end
end
