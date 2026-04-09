defmodule Metadata.Models.PowerState do
  use Ecto.Schema
  import Ecto.Changeset

  schema "power_state_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :delay, :string, default: "now"
    field :mode, :string
    field :message, :string
    field :timeout, :integer, default: 30
    field :condition, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:delay, :mode, :message, :timeout, :condition])
    |> validate_required([:mode])
    |> validate_inclusion(:mode, ~w(poweroff reboot halt))
  end
end
