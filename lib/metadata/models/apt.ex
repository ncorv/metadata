defmodule Metadata.Models.Apt do
  use Ecto.Schema
  import Ecto.Changeset

  schema "apt_configs" do
    belongs_to :config, Metadata.Models.Config,
      type: :string, references: :mac, foreign_key: :config_mac

    field :preserve_sources_list, :boolean
    field :disable_suites, {:array, :string}, default: []
    field :primary, :map
    field :security, :map
    field :add_apt_repo_match, :string
    field :debconf_selections, :map
    field :sources_list, :string
    field :conf, :string
    field :http_proxy, :string
    field :https_proxy, :string
    field :ftp_proxy, :string
    field :sources, :map

    timestamps(type: :utc_datetime)
  end

  @optional [
    :preserve_sources_list, :disable_suites, :primary, :security,
    :add_apt_repo_match, :debconf_selections, :sources_list, :conf,
    :http_proxy, :https_proxy, :ftp_proxy, :sources
  ]

  def changeset(struct, attrs) do
    struct
    |> cast(attrs, @optional)
  end
end
