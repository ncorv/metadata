defmodule Metadata.EctoTypes.EncryptedBinaryTest do
  use ExUnit.Case, async: true

  alias Metadata.EctoTypes.EncryptedBinary
  alias Metadata.Encryption

  describe "type/0" do
    test "returns :binary" do
      assert EncryptedBinary.type() == :binary
    end
  end

  describe "cast/1" do
    test "returns plaintext unchanged (no encryption at cast time)" do
      plaintext = "my-ssh-private-key"
      assert {:ok, ^plaintext} = EncryptedBinary.cast(plaintext)
    end

    test "same plaintext produces identical cast result (deterministic, no crypto)" do
      {:ok, v1} = EncryptedBinary.cast("same key")
      {:ok, v2} = EncryptedBinary.cast("same key")
      assert v1 == v2
    end

    test "returns {:ok, nil} for nil" do
      assert {:ok, nil} = EncryptedBinary.cast(nil)
    end

    test "returns {:ok, nil} for empty string" do
      assert {:ok, nil} = EncryptedBinary.cast("")
    end

    test "returns :error for non-binary input" do
      assert :error = EncryptedBinary.cast(12345)
      assert :error = EncryptedBinary.cast(%{key: "val"})
    end
  end

  describe "dump/1" do
    test "encrypts plaintext before writing to DB" do
      plaintext = "test-key-data"
      assert {:ok, encrypted} = EncryptedBinary.dump(plaintext)
      # Encrypted value is different from the plaintext
      refute encrypted == plaintext
      # And it is longer (IV + ciphertext + tag overhead)
      assert byte_size(encrypted) == byte_size(plaintext) + 32
    end

    test "same plaintext produces different ciphertext each dump (random IV)" do
      {:ok, enc1} = EncryptedBinary.dump("same key")
      {:ok, enc2} = EncryptedBinary.dump("same key")
      refute enc1 == enc2
    end

    test "returns {:ok, nil} for nil" do
      assert {:ok, nil} = EncryptedBinary.dump(nil)
    end

    test "returns :error for non-binary" do
      assert :error = EncryptedBinary.dump(:not_binary)
    end
  end

  describe "load/1" do
    test "decrypts an encrypted binary and returns {:ok, plaintext}" do
      plaintext = "decrypted-content"
      encrypted = Encryption.encrypt(plaintext)
      assert {:ok, ^plaintext} = EncryptedBinary.load(encrypted)
    end

    test "returns {:ok, nil} for nil" do
      assert {:ok, nil} = EncryptedBinary.load(nil)
    end

    test "returns :error for corrupted binary" do
      assert :error = EncryptedBinary.load(<<1, 2, 3>>)
    end

    test "returns :error for non-binary" do
      assert :error = EncryptedBinary.load(:not_binary)
    end
  end

  describe "full cast → dump → load roundtrip" do
    test "value survives the full Ecto type lifecycle" do
      plaintext = "-----BEGIN OPENSSH PRIVATE KEY-----\nfake-key-data\n-----END OPENSSH PRIVATE KEY-----\n"

      {:ok, after_cast} = EncryptedBinary.cast(plaintext)
      {:ok, after_dump} = EncryptedBinary.dump(after_cast)
      {:ok, after_load} = EncryptedBinary.load(after_dump)

      # cast keeps plaintext; dump encrypts it; load decrypts back to plaintext
      assert after_cast == plaintext
      refute after_dump == plaintext
      assert after_load == plaintext
    end
  end
end
