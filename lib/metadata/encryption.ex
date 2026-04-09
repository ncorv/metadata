defmodule Metadata.Encryption do
  @moduledoc """
  AES-256-GCM field-level encryption for sensitive database columns.

  The encryption key is derived from the HYPERVISOR_ENCRYPTION_KEY environment
  variable (preferred) or falls back to SECRET_KEY_BASE via PBKDF2-HMAC-SHA256.

  Each encrypt/1 call generates a fresh 16-byte random IV, so the same plaintext
  produces a different ciphertext each time.  The stored binary layout is:

      <<iv::binary-16, ciphertext::binary, tag::binary-16>>
  """

  @aad ""
  @iv_bytes 16
  @tag_bytes 16
  @pbkdf2_iterations 100_000
  @pbkdf2_salt "hypervisor_key"
  @key_bytes 32

  @spec encrypt(binary()) :: binary()
  def encrypt(plaintext) when is_binary(plaintext) do
    key = get_key()
    iv = :crypto.strong_rand_bytes(@iv_bytes)
    {ciphertext, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, plaintext, @aad, @tag_bytes, true)
    <<iv::binary-16, ciphertext::binary, tag::binary-16>>
  end

  @spec decrypt(binary()) :: {:ok, binary()} | {:error, String.t()}
  def decrypt(<<iv::binary-16, rest::binary>>) when byte_size(rest) >= @tag_bytes do
    tag_offset = byte_size(rest) - @tag_bytes
    <<ciphertext::binary-size(tag_offset), tag::binary-16>> = rest
    key = get_key()

    try do
      case :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, ciphertext, @aad, tag, false) do
        plaintext when is_binary(plaintext) -> {:ok, plaintext}
        :error -> {:error, "decryption_failed"}
      end
    rescue
      _ -> {:error, "decryption_failed"}
    end
  end

  def decrypt(_), do: {:error, "invalid_ciphertext"}

  # ---------------------------------------------------------------------------
  # Key derivation
  # ---------------------------------------------------------------------------

  @spec get_key() :: binary()
  def get_key do
    case System.get_env("HYPERVISOR_ENCRYPTION_KEY") do
      nil ->
        derive_from_secret_key_base()

      raw when byte_size(raw) >= @key_bytes ->
        # Use the first 32 bytes directly if it's already long enough
        binary_part(raw, 0, @key_bytes)

      raw ->
        # Stretch short explicit keys via PBKDF2 too
        pbkdf2(raw)
    end
  end

  defp derive_from_secret_key_base do
    secret =
      Application.get_env(:metadata, MetadataWeb.Endpoint)[:secret_key_base] ||
        System.get_env("SECRET_KEY_BASE") ||
        raise "SECRET_KEY_BASE is not set; cannot derive hypervisor encryption key"

    pbkdf2(secret)
  end

  defp pbkdf2(secret) do
    :crypto.pbkdf2_hmac(:sha256, secret, @pbkdf2_salt, @pbkdf2_iterations, @key_bytes)
  end
end
