defmodule Metadata.EncryptionTest do
  use ExUnit.Case, async: true

  import Bitwise, only: [bxor: 2]

  alias Metadata.Encryption

  describe "encrypt/1 and decrypt/1" do
    test "roundtrip: decrypt(encrypt(plaintext)) == plaintext" do
      plaintext = "this is a test secret"
      encrypted = Encryption.encrypt(plaintext)
      assert {:ok, ^plaintext} = Encryption.decrypt(encrypted)
    end

    test "roundtrip works for binary data (PEM key-like content)" do
      pem = """
      -----BEGIN OPENSSH PRIVATE KEY-----
      b3BlbnNzaC1rZXktdjEAAAAA
      -----END OPENSSH PRIVATE KEY-----
      """

      encrypted = Encryption.encrypt(pem)
      assert {:ok, ^pem} = Encryption.decrypt(encrypted)
    end

    test "roundtrip works for empty string" do
      encrypted = Encryption.encrypt("")
      assert {:ok, ""} = Encryption.decrypt(encrypted)
    end

    test "roundtrip works for large payload" do
      plaintext = String.duplicate("a", 10_000)
      encrypted = Encryption.encrypt(plaintext)
      assert {:ok, ^plaintext} = Encryption.decrypt(encrypted)
    end

    test "same plaintext produces different ciphertext each call (random IV)" do
      plaintext = "same input"
      enc1 = Encryption.encrypt(plaintext)
      enc2 = Encryption.encrypt(plaintext)
      refute enc1 == enc2
    end

    test "encrypted output is longer than plaintext (IV + tag overhead)" do
      plaintext = "hello"
      encrypted = Encryption.encrypt(plaintext)
      # Exactly 16 (IV) + len(plaintext) + 16 (tag) bytes
      assert byte_size(encrypted) == byte_size(plaintext) + 32
    end

    test "decrypt returns error for corrupted ciphertext" do
      plaintext = "secret data"
      encrypted = Encryption.encrypt(plaintext)

      # Flip a byte in the ciphertext (not in the IV or tag)
      # Layout: <<iv::16, ciphertext::n, tag::16>>
      # Extract middle by splitting from front and back
      <<iv::binary-16, rest::binary>> = encrypted
      mid_size = byte_size(rest) - 16
      <<mid::binary-size(mid_size), tag::binary-16>> = rest
      corrupted_mid = corrupt_binary(mid)
      corrupted = iv <> corrupted_mid <> tag

      assert {:error, _} = Encryption.decrypt(corrupted)
    end

    test "decrypt returns error for tampered authentication tag" do
      plaintext = "secret"
      encrypted = Encryption.encrypt(plaintext)

      # Flip a bit in the authentication tag (last 16 bytes).  XOR guarantees the
      # byte actually changes, avoiding the 1/256 false-pass when the original
      # byte happens to equal the replacement value.
      size = byte_size(encrypted)
      <<rest::binary-size(size - 1), last_byte>> = encrypted
      tampered = <<rest::binary, bxor(last_byte, 0xFF)>>

      assert {:error, _} = Encryption.decrypt(tampered)
    end

    test "decrypt returns error for truncated binary" do
      assert {:error, _} = Encryption.decrypt(<<1, 2, 3>>)
    end

    test "decrypt returns error for empty binary" do
      assert {:error, _} = Encryption.decrypt("")
    end
  end

  describe "get_key/0" do
    test "returns a 32-byte binary" do
      key = Encryption.get_key()
      assert is_binary(key)
      assert byte_size(key) == 32
    end

    test "returns the same key on repeated calls (deterministic)" do
      assert Encryption.get_key() == Encryption.get_key()
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp corrupt_binary(<<byte, rest::binary>>) do
    <<bxor(byte, 0xFF)>> <> rest
  end

  defp corrupt_binary(""), do: ""
end
