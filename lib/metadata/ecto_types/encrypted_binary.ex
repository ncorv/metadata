defmodule Metadata.EctoTypes.EncryptedBinary do
  @moduledoc """
  Custom Ecto type that transparently encrypts on write and decrypts on read.

  Use in schemas as:

      field :ssh_private_key, Metadata.EctoTypes.EncryptedBinary

  The DB column type must be `:binary` (bytea in PostgreSQL).

  Lifecycle:
    - cast/1  ... accepts plaintext from the user; stores as plaintext in the changeset
    - dump/1  ... encrypts plaintext just before writing to the database
    - load/1  ... decrypts the stored binary after reading from the database
  """

  use Ecto.Type

  alias Metadata.Encryption

  @impl true
  def type, do: :binary

  # Receives value from the application (form params, etc.).
  # Keeps it as plaintext in memory ... no crypto at validation time.
  @impl true
  def cast(nil), do: {:ok, nil}
  def cast(""), do: {:ok, nil}

  def cast(plaintext) when is_binary(plaintext) do
    {:ok, plaintext}
  end

  def cast(_), do: :error

  # Called just before the value is written to the database.
  # Encrypts the plaintext here, where it is safe to do so.
  @impl true
  def dump(nil), do: {:ok, nil}

  def dump(value) when is_binary(value) do
    {:ok, Encryption.encrypt(value)}
  rescue
    _ -> :error
  end

  def dump(_), do: :error

  # Called after a value is read from the database.
  # Decrypts the stored ciphertext back to plaintext.
  @impl true
  def load(nil), do: {:ok, nil}

  def load(encrypted) when is_binary(encrypted) do
    case Encryption.decrypt(encrypted) do
      {:ok, plaintext} -> {:ok, plaintext}
      {:error, _} -> :error
    end
  end

  def load(_), do: :error

  @impl true
  def equal?(a, b), do: a == b
end
