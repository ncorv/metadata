defmodule Metadata.Models.Hypervisor do
  @moduledoc """
  Ecto schema for hypervisor hosts.

  Hypervisors are KVM/libvirt machines managed over SSH. The primary key is the
  PXE MAC address (normalised to 12 lower-case hex digits, separators stripped)
  which links this record to the matching `Config` and `Instance`.

  SSH private keys are stored encrypted at rest via `Metadata.EctoTypes.EncryptedBinary`.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Metadata.EctoTypes.EncryptedBinary

  @type t() :: %__MODULE__{
          mac: String.t() | nil,
          label: String.t() | nil,
          ip_address: String.t() | nil,
          ssh_username: String.t() | nil,
          ssh_private_key: binary() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @primary_key {:mac, :string, autogenerate: false}
  schema "hypervisors" do
    field :label, :string
    field :ip_address, :string
    field :ssh_username, :string
    field :ssh_private_key, EncryptedBinary

    timestamps(type: :utc_datetime)
  end

  @doc "Shared base changeset ... validates MAC, IP, and SSH username."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = hypervisor, attrs) do
    hypervisor
    |> cast(attrs, [:mac, :label, :ip_address, :ssh_username, :ssh_private_key])
    |> normalize_mac()
    |> validate_required([:mac, :ip_address, :ssh_username])
    |> validate_mac()
    |> validate_length(:ssh_username, min: 1, max: 255)
    |> validate_ip_address()
    |> unique_constraint(:mac, name: :hypervisors_pkey)
  end

  @doc "Changeset for creating ... requires ssh_private_key."
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = hypervisor, attrs) do
    hypervisor
    |> changeset(attrs)
    |> validate_required([:ssh_private_key], message: "is required when creating a hypervisor")
  end

  @doc "Changeset for updating ... ssh_private_key is optional (keeps existing if omitted)."
  @spec update_changeset(t(), map()) :: Ecto.Changeset.t()
  def update_changeset(%__MODULE__{} = hypervisor, attrs) do
    changeset(hypervisor, attrs)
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

  defp validate_ip_address(changeset) do
    validate_change(changeset, :ip_address, fn :ip_address, ip ->
      ipv4 = ~r/^(\d{1,3}\.){3}\d{1,3}$/
      ipv6 = ~r/^[0-9a-fA-F:]+$/

      if Regex.match?(ipv4, ip) || Regex.match?(ipv6, ip) do
        []
      else
        [ip_address: "must be a valid IPv4 or IPv6 address"]
      end
    end)
  end
end
