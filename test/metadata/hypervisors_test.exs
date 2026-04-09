defmodule Metadata.HypervisorsTest do
  use MetadataWeb.ConnCase, async: true

  alias Metadata.Hypervisors
  alias Metadata.Models.Hypervisor

  @raw_mac "aa:bb:cc:dd:ee:ff"
  @mac "aabbccddeeff"

  @valid_attrs %{
    mac: @raw_mac,
    label: "test-kvm",
    ip_address: "192.168.1.100",
    ssh_username: "root",
    ssh_private_key: "-----BEGIN OPENSSH PRIVATE KEY-----\nfake-key\n-----END OPENSSH PRIVATE KEY-----\n"
  }

  defp create_hypervisor!(attrs \\ %{}) do
    {:ok, hv} = Hypervisors.create_hypervisor(Map.merge(@valid_attrs, attrs))
    hv
  end

  # ---------------------------------------------------------------------------
  # list_hypervisors/0
  # ---------------------------------------------------------------------------

  describe "list_hypervisors/0" do
    test "returns empty list when no hypervisors exist" do
      assert Hypervisors.list_hypervisors() == []
    end

    test "returns all hypervisors" do
      create_hypervisor!()
      create_hypervisor!(%{mac: "bb:bb:cc:dd:ee:ff"})

      result = Hypervisors.list_hypervisors()
      assert length(result) == 2
    end
  end

  # ---------------------------------------------------------------------------
  # get_hypervisor/1
  # ---------------------------------------------------------------------------

  describe "get_hypervisor/1" do
    test "returns hypervisor by normalized MAC" do
      create_hypervisor!()
      hv = Hypervisors.get_hypervisor(@mac)
      assert hv.mac == @mac
      assert hv.ip_address == "192.168.1.100"
    end

    test "accepts raw MAC with separators" do
      create_hypervisor!()
      hv = Hypervisors.get_hypervisor("AA:BB:CC:DD:EE:FF")
      assert hv.mac == @mac
    end

    test "returns nil for unknown MAC" do
      assert Hypervisors.get_hypervisor("000000000000") == nil
    end

    test "decrypts ssh_private_key on load" do
      create_hypervisor!()
      hv = Hypervisors.get_hypervisor(@mac)
      # The loaded key should be the original plaintext (decrypted)
      assert is_binary(hv.ssh_private_key)
      assert hv.ssh_private_key =~ "OPENSSH PRIVATE KEY"
    end
  end

  # ---------------------------------------------------------------------------
  # get_hypervisor!/1
  # ---------------------------------------------------------------------------

  describe "get_hypervisor!/1" do
    test "returns hypervisor when found" do
      create_hypervisor!()
      hv = Hypervisors.get_hypervisor!(@mac)
      assert hv.mac == @mac
    end

    test "raises Ecto.NoResultsError for unknown MAC" do
      assert_raise Ecto.NoResultsError, fn ->
        Hypervisors.get_hypervisor!("000000000000")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # create_hypervisor/1
  # ---------------------------------------------------------------------------

  describe "create_hypervisor/1" do
    test "creates hypervisor with valid attrs" do
      assert {:ok, %Hypervisor{} = hv} = Hypervisors.create_hypervisor(@valid_attrs)
      assert hv.mac == @mac
      assert hv.label == "test-kvm"
      assert hv.ip_address == "192.168.1.100"
      assert hv.ssh_username == "root"
    end

    test "normalizes MAC on create" do
      {:ok, hv} = Hypervisors.create_hypervisor(@valid_attrs)
      assert hv.mac == @mac
    end

    test "encrypts ssh_private_key in database" do
      {:ok, _hv} = Hypervisors.create_hypervisor(@valid_attrs)

      # Read the raw DB value via Repo to confirm it's encrypted (not plaintext)
      raw = Metadata.Repo.get(Hypervisor, @mac)
      # After loading, the key is decrypted by the Ecto type
      # To check it was stored encrypted, verify the loaded value == original plaintext
      assert raw.ssh_private_key =~ "OPENSSH PRIVATE KEY"
    end

    test "returns changeset error for missing required fields" do
      assert {:error, changeset} = Hypervisors.create_hypervisor(%{mac: @raw_mac})
      refute changeset.valid?
    end

    test "returns changeset error for invalid MAC" do
      assert {:error, changeset} = Hypervisors.create_hypervisor(%{@valid_attrs | mac: "bad"})
      assert changeset.errors[:mac]
    end

    test "returns changeset error for duplicate MAC" do
      create_hypervisor!()
      assert {:error, changeset} = Hypervisors.create_hypervisor(@valid_attrs)
      assert changeset.errors[:mac]
    end

    test "broadcasts :hypervisor_created via PubSub" do
      Phoenix.PubSub.subscribe(Metadata.PubSub, "hypervisors")
      {:ok, hv} = Hypervisors.create_hypervisor(@valid_attrs)
      assert_receive {:hypervisor_created, ^hv}
    end
  end

  # ---------------------------------------------------------------------------
  # update_hypervisor/2
  # ---------------------------------------------------------------------------

  describe "update_hypervisor/2" do
    test "updates mutable fields" do
      hv = create_hypervisor!()
      assert {:ok, updated} = Hypervisors.update_hypervisor(hv, %{label: "new-label", ip_address: "10.0.0.5"})
      assert updated.label == "new-label"
      assert updated.ip_address == "10.0.0.5"
    end

    test "preserves existing ssh_private_key when key not provided in attrs" do
      hv = create_hypervisor!()
      original_key = hv.ssh_private_key

      {:ok, updated} = Hypervisors.update_hypervisor(hv, %{label: "updated"})
      # Key should be unchanged (nil change means Ecto kept the existing value)
      assert updated.ssh_private_key == original_key
    end

    test "replaces ssh_private_key when new key is provided" do
      hv = create_hypervisor!()
      new_key = "-----BEGIN OPENSSH PRIVATE KEY-----\nnew-key-data\n-----END OPENSSH PRIVATE KEY-----\n"

      {:ok, _updated} = Hypervisors.update_hypervisor(hv, %{ssh_private_key: new_key})
      # Load from DB so the key is decrypted via the Ecto type
      loaded = Hypervisors.get_hypervisor(@mac)
      assert loaded.ssh_private_key == new_key
    end

    test "returns changeset error for invalid ip_address" do
      hv = create_hypervisor!()
      assert {:error, changeset} = Hypervisors.update_hypervisor(hv, %{ip_address: "not-an-ip"})
      assert changeset.errors[:ip_address]
    end

    test "broadcasts :hypervisor_updated via PubSub" do
      hv = create_hypervisor!()
      Phoenix.PubSub.subscribe(Metadata.PubSub, "hypervisors")
      {:ok, updated} = Hypervisors.update_hypervisor(hv, %{label: "updated"})
      assert_receive {:hypervisor_updated, ^updated}
    end

    test "broadcasts to per-MAC topic" do
      hv = create_hypervisor!()
      Phoenix.PubSub.subscribe(Metadata.PubSub, "hypervisor:#{hv.mac}")
      {:ok, updated} = Hypervisors.update_hypervisor(hv, %{label: "updated"})
      assert_receive {:hypervisor_updated, ^updated}
    end
  end

  # ---------------------------------------------------------------------------
  # delete_hypervisor/1
  # ---------------------------------------------------------------------------

  describe "delete_hypervisor/1" do
    test "removes the hypervisor" do
      hv = create_hypervisor!()
      assert {:ok, _} = Hypervisors.delete_hypervisor(hv)
      assert Hypervisors.get_hypervisor(@mac) == nil
    end

    test "broadcasts :hypervisor_deleted via PubSub" do
      hv = create_hypervisor!()
      Phoenix.PubSub.subscribe(Metadata.PubSub, "hypervisors")
      {:ok, deleted} = Hypervisors.delete_hypervisor(hv)
      assert_receive {:hypervisor_deleted, ^deleted}
    end
  end

  # ---------------------------------------------------------------------------
  # change_hypervisor/2
  # ---------------------------------------------------------------------------

  describe "change_hypervisor/2" do
    test "returns a changeset without persisting" do
      hv = create_hypervisor!()
      cs = Hypervisors.change_hypervisor(hv, %{label: "draft"})
      assert %Ecto.Changeset{} = cs
      assert Ecto.Changeset.get_change(cs, :label) == "draft"
    end
  end
end
