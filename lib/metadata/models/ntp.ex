defmodule Metadata.Models.NTP do
  use Ecto.Schema
  import Ecto.Changeset

  schema "ntp_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :enabled, :boolean, default: true
    field :ntp_client, :string
    field :pools, {:array, :string}, default: []
    field :servers, {:array, :string}, default: []
    field :peers, {:array, :string}, default: []
    field :allow, {:array, :string}, default: []

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:enabled, :ntp_client, :pools, :servers, :peers, :allow])
  end
end
