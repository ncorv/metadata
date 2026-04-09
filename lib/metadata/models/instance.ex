defmodule Metadata.Models.Instance do
  use Ecto.Schema
  import Ecto.Changeset

  alias Metadata.Models.Config

  @valid_distros ["ubuntu", "debian", "fedora", "centos", "rocky", "alma", "arch"]
  @valid_statuses ["created", "provisioned", "deployed", "error"]

  # ordered stages reported by the provisioning script (ephemeral Alpine).
  # forward-only: each stage implies all prior stages completed.
  @provision_stages [
    "modloop_loaded",
    "drivers_loaded",
    "config_fetched",
    "disk_identified",
    "image_downloaded",
    "image_written",
    "cloud_init_overlay",
    "script_complete"
  ]

  @type t() :: %__MODULE__{
    config_mac: String.t() | nil,
    distro: String.t() | nil,
    image_url: String.t() | nil,
    status: String.t(),
    provision_stage: String.t() | nil,
    inserted_at: DateTime.t() | nil,
    updated_at: DateTime.t() | nil
  }

  schema "instances" do
    field :distro,          :string
    field :image_url,       :string
    field :status,          :string, default: "created"
    field :provision_stage, :string

    belongs_to :config, Config,
      foreign_key: :config_mac,
      references:  :mac,
      type:        :string

    timestamps(type: :utc_datetime)
  end

  def changeset(instance, attrs) do
    instance
    |> cast(attrs, [:config_mac, :distro, :image_url, :status, :provision_stage])
    |> validate_required([:distro, :image_url])
    |> validate_inclusion(:distro, @valid_distros,
        message: "must be one of: #{Enum.join(@valid_distros, ", ")}")
    |> validate_inclusion(:status, @valid_statuses,
        message: "must be one of: #{Enum.join(@valid_statuses, ", ")}")
    |> validate_inclusion(:provision_stage, @provision_stages,
        message: "must be one of: #{Enum.join(@provision_stages, ", ")}")
    |> validate_format(:image_url, ~r/^https?:\/\//,
        message: "must be an http or https URL")
    |> normalize_mac()
    |> validate_mac()
    |> foreign_key_constraint(:config_mac, message: "no config exists with this MAC address")
    |> unique_constraint(:config_mac)
  end

  def status_changeset(instance, attrs) do
    instance
    |> cast(attrs, [:status, :provision_stage])
    |> validate_inclusion(:status, @valid_statuses,
        message: "must be one of: #{Enum.join(@valid_statuses, ", ")}")
    # provision_stage is intentionally unvalidated here ... the provisioning
    # script owns this field and may report arbitrary stage names.
  end

  def valid_statuses, do: @valid_statuses
  def provision_stages, do: @provision_stages

  defp normalize_mac(changeset) do
    case get_change(changeset, :config_mac) do
      nil -> changeset
      mac -> put_change(changeset, :config_mac, Config.do_normalize_mac(mac))
    end
  end

  defp validate_mac(changeset) do
    case get_change(changeset, :config_mac) do
      nil -> changeset
      ""  -> changeset
      mac ->
        if Regex.match?(~r/^[0-9a-f]{12}$/, mac) do
          changeset
        else
          add_error(changeset, :config_mac, "must be a valid 12-hex-digit MAC address (e.g. aa:bb:cc:dd:ee:ff)")
        end
    end
  end
end
