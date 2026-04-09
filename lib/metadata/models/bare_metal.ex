defmodule Metadata.Models.BareMetal do
  @moduledoc """
  Ecto schema for bare metal hosts.

  A bare metal host is a physical machine identified by its PXE boot MAC address
  (normalised to 12 lower-case hex digits, separators stripped). Each host may
  have both a Redfish endpoint (preferred) and an IPMI host configured; the BMC
  username/password pair is shared between the two protocols.

  BMC passwords are stored encrypted at rest via `Metadata.EctoTypes.EncryptedBinary`.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Metadata.EctoTypes.EncryptedBinary

  @type t() :: %__MODULE__{
          mac: String.t() | nil,
          hostname: String.t() | nil,
          redfish_endpoint: String.t() | nil,
          ipmi_host: String.t() | nil,
          bmc_username: String.t() | nil,
          bmc_password: binary() | nil,
          bmc_vendor: String.t() | nil,
          vnc_port: non_neg_integer() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @primary_key {:mac, :string, autogenerate: false}
  schema "bare_metals" do
    field :hostname, :string
    field :redfish_endpoint, :string
    field :ipmi_host, :string
    field :bmc_username, :string
    field :bmc_password, EncryptedBinary
    field :bmc_vendor, :string
    field :vnc_port, :integer, default: 5900

    timestamps(type: :utc_datetime)
  end

  @fields [:mac, :hostname, :redfish_endpoint, :ipmi_host, :bmc_username, :bmc_password, :bmc_vendor, :vnc_port]

  @doc "Changeset for creating a new bare metal host."
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = bare_metal, attrs) do
    bare_metal
    |> cast(attrs, @fields)
    |> normalize_mac()
    |> validate_required([:mac])
    |> validate_mac()
    |> unique_constraint(:mac, name: :bare_metals_pkey)
  end

  @doc "Changeset for updating a bare metal host."
  @spec update_changeset(t(), map()) :: Ecto.Changeset.t()
  def update_changeset(%__MODULE__{} = bare_metal, attrs) do
    bare_metal
    |> cast(attrs, @fields)
    |> normalize_mac()
    |> validate_required([:mac])
    |> validate_mac()
    |> unique_constraint(:mac, name: :bare_metals_pkey)
  end

  # ---------------------------------------------------------------------------
  # MAC helpers (public so context can call do_normalize_mac for lookups)
  # ---------------------------------------------------------------------------

  @spec do_normalize_mac(String.t()) :: String.t()
  def do_normalize_mac(mac) when is_binary(mac) do
    mac
    |> String.downcase()
    |> String.replace(~r/[:\-\.]/, "")
  end

  def do_normalize_mac(other), do: other

  # ---------------------------------------------------------------------------
  # Private changeset helpers
  # ---------------------------------------------------------------------------

  defp normalize_mac(changeset) do
    case get_change(changeset, :mac) do
      nil -> changeset
      mac -> put_change(changeset, :mac, do_normalize_mac(mac))
    end
  end

  defp validate_mac(changeset) do
    validate_change(changeset, :mac, fn :mac, mac ->
      if Regex.match?(~r/^[0-9a-f]{12}$/, mac) do
        []
      else
        [mac: "must be a valid 12-hex-digit MAC address (separators are stripped automatically)"]
      end
    end)
  end
end
