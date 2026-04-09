defmodule Metadata.Models.SSH do
  use Ecto.Schema
  import Ecto.Changeset

  schema "ssh_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :emit_keys_to_console, :boolean, default: true
    field :ssh_key_console_blacklist, {:array, :string}, default: []
    field :ssh_fp_console_blacklist, {:array, :string}, default: []

    timestamps(type: :utc_datetime)
  end

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, [:emit_keys_to_console, :ssh_key_console_blacklist, :ssh_fp_console_blacklist])
  end
end
