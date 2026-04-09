defmodule Metadata.Models.HypervisorTest do
  use ExUnit.Case, async: true

  alias Metadata.Models.Hypervisor

  @valid_attrs %{
    mac: "aa:bb:cc:dd:ee:ff",
    label: "prod-kvm-01",
    ip_address: "192.168.1.10",
    ssh_username: "root",
    ssh_private_key: "-----BEGIN OPENSSH PRIVATE KEY-----\nfake-key-data\n-----END OPENSSH PRIVATE KEY-----\n"
  }

  # ---------------------------------------------------------------------------
  # do_normalize_mac/1
  # ---------------------------------------------------------------------------

  describe "do_normalize_mac/1" do
    test "lowercases hex characters" do
      assert Hypervisor.do_normalize_mac("AA:BB:CC:DD:EE:FF") == "aabbccddeeff"
    end

    test "strips colon separators" do
      assert Hypervisor.do_normalize_mac("aa:bb:cc:dd:ee:ff") == "aabbccddeeff"
    end

    test "strips dash separators" do
      assert Hypervisor.do_normalize_mac("AA-BB-CC-DD-EE-FF") == "aabbccddeeff"
    end

    test "strips dot separators" do
      assert Hypervisor.do_normalize_mac("aabb.ccdd.eeff") == "aabbccddeeff"
    end

    test "accepts already-normalized MAC" do
      assert Hypervisor.do_normalize_mac("aabbccddeeff") == "aabbccddeeff"
    end

    test "handles mixed separators and case" do
      assert Hypervisor.do_normalize_mac("AA:bb-CC:dd.EE:ff") == "aabbccddeeff"
    end
  end

  # ---------------------------------------------------------------------------
  # create_changeset/2
  # ---------------------------------------------------------------------------

  describe "create_changeset/2" do
    test "valid attrs produce a valid changeset" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, @valid_attrs)
      assert cs.valid?
    end

    test "normalizes MAC address in changeset" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, @valid_attrs)
      assert Ecto.Changeset.get_change(cs, :mac) == "aabbccddeeff"
    end

    test "requires mac" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, Map.delete(@valid_attrs, :mac))
      refute cs.valid?
      assert "can't be blank" in errors_on(cs, :mac)
    end

    test "requires ip_address" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, Map.delete(@valid_attrs, :ip_address))
      refute cs.valid?
      assert "can't be blank" in errors_on(cs, :ip_address)
    end

    test "requires ssh_username" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, Map.delete(@valid_attrs, :ssh_username))
      refute cs.valid?
      assert "can't be blank" in errors_on(cs, :ssh_username)
    end

    test "requires ssh_private_key on create" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, Map.delete(@valid_attrs, :ssh_private_key))
      refute cs.valid?
      assert Enum.any?(errors_on(cs, :ssh_private_key), &String.contains?(&1, "required"))
    end

    test "label is optional" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, Map.delete(@valid_attrs, :label))
      assert cs.valid?
    end

    test "rejects invalid MAC (non-hex)" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, %{@valid_attrs | mac: "not-a-mac-address"})
      refute cs.valid?
      assert Enum.any?(errors_on(cs, :mac), &String.contains?(&1, "valid"))
    end

    test "rejects MAC that is too short" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, %{@valid_attrs | mac: "aabb"})
      refute cs.valid?
    end

    test "rejects MAC that is too long" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, %{@valid_attrs | mac: "aabbccddeeff00"})
      refute cs.valid?
    end

    test "accepts valid IPv4 address" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, %{@valid_attrs | ip_address: "10.0.0.1"})
      assert cs.valid?
    end

    test "accepts valid IPv6 address" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, %{@valid_attrs | ip_address: "::1"})
      assert cs.valid?
    end

    test "rejects clearly invalid IP address" do
      cs = Hypervisor.create_changeset(%Hypervisor{}, %{@valid_attrs | ip_address: "not-an-ip"})
      refute cs.valid?
      assert Enum.any?(errors_on(cs, :ip_address), &String.contains?(&1, "valid"))
    end
  end

  # ---------------------------------------------------------------------------
  # update_changeset/2
  # ---------------------------------------------------------------------------

  describe "update_changeset/2" do
    test "ssh_private_key is optional on update" do
      existing = %Hypervisor{
        mac: "aabbccddeeff",
        ip_address: "192.168.1.10",
        ssh_username: "root",
        ssh_private_key: "encrypted-binary"
      }

      cs = Hypervisor.update_changeset(existing, %{label: "updated-label"})
      assert cs.valid?
      # Key field has no change (was not set)
      assert Ecto.Changeset.get_change(cs, :ssh_private_key) == nil
    end

    test "can update ip_address and ssh_username" do
      existing = %Hypervisor{
        mac: "aabbccddeeff",
        ip_address: "192.168.1.10",
        ssh_username: "root",
        ssh_private_key: "encrypted-binary"
      }

      cs = Hypervisor.update_changeset(existing, %{
        ip_address: "10.0.0.5",
        ssh_username: "ubuntu"
      })

      assert cs.valid?
      assert Ecto.Changeset.get_change(cs, :ip_address) == "10.0.0.5"
      assert Ecto.Changeset.get_change(cs, :ssh_username) == "ubuntu"
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp errors_on(changeset, field) do
    changeset.errors
    |> Keyword.get_values(field)
    |> Enum.map(fn {msg, opts} ->
      Regex.replace(~r/%\{(\w+)\}/, msg, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
