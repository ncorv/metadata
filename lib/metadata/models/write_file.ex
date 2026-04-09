defmodule Metadata.Models.WriteFile do
  use Ecto.Schema
  import Ecto.Changeset

  schema "write_files" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :position, :integer, default: 0
    field :path, :string
    field :content, :string
    field :owner, :string, default: "root:root"
    field :permissions, :string, default: "0644"
    field :encoding, :string, default: "text/plain"
    field :append, :boolean, default: false
    field :defer, :boolean, default: false

    timestamps(type: :utc_datetime)
  end

  @required [:path]
  @optional [:position, :content, :owner, :permissions, :encoding, :append, :defer]

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, @required ++ @optional)
    |> validate_required(@required)
    |> validate_inclusion(:encoding, ~w(text/plain base64 gzip gz+base64 gz+b64))
  end
end
