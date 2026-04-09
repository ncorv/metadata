defmodule Metadata.DHCP.PacketTest do
  use ExUnit.Case, async: true

  alias Metadata.DHCP.Packet

  # fixtures

  defp discover_bios(opts \\ []) do
    mac  = Keyword.get(opts, :mac,  <<0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF>>)
    xid  = Keyword.get(opts, :xid,  0xDEADBEEF)
    arch = Keyword.get(opts, :arch, nil)

    class_id_opt = <<60, 9>> <> "PXEClient"
    arch_opt     = if arch, do: <<93, 2, arch::16>>, else: <<>>
    msg_type_opt = <<53, 1, 1>>  # DHCP DISCOVER

    options = msg_type_opt <> class_id_opt <> arch_opt <> <<255>>

    build_packet(1, xid, 0, mac, options)
  end

  defp discover_uefi_x64 do
    discover_bios(arch: 0x0007)
  end

  defp discover_uefi_arm64 do
    discover_bios(arch: 0x000B)
  end

  defp discover_non_pxe do
    options =
      <<53, 1, 1>> <>            # DISCOVER
      <<60, 7>> <> "Generic" <>  # non-PXE class
      <<255>>

    build_packet(1, 0x12345678, 0, <<1, 2, 3, 4, 5, 6>>, options)
  end

  defp request_for(server_ip_bin) do
    options =
      <<53, 1, 3>> <>                    # REQUEST
      <<60, 9>> <> "PXEClient" <>
      <<54, 4>> <> server_ip_bin <>      # server identifier
      <<255>>

    build_packet(1, 0xCAFEBABE, 0, <<0xDE, 0xAD, 0x00, 0x00, 0x00, 0x01>>, options)
  end

  defp build_packet(op, xid, flags, mac, options) do
    chaddr = mac <> :binary.copy(<<0>>, 16 - byte_size(mac))

    <<
      op::8, 1::8, byte_size(mac)::8, 0::8,
      xid::32,
      0::16, flags::16,
      0::32, 0::32, 0::32, 0::32,
      chaddr::binary,
      0::(64 * 8),
      0::(128 * 8),
      99, 130, 83, 99,
      options::binary
    >>
  end

  defp get_option(packet_bin, code) do
    <<_header::binary-size(236), 99, 130, 83, 99, opts::binary>> = packet_bin
    scan_option(opts, code)
  end

  defp scan_option(<<>>, _code), do: nil
  defp scan_option(<<255, _::binary>>, _code), do: nil
  defp scan_option(<<0, rest::binary>>, code), do: scan_option(rest, code)
  defp scan_option(<<c::8, len::8, value::binary-size(len), rest::binary>>, code) do
    if c == code, do: value, else: scan_option(rest, code)
  end

  describe "decode/1" do
    test "decodes a PXE DISCOVER from a BIOS client" do
      raw = discover_bios(xid: 0x11223344, mac: <<1, 2, 3, 4, 5, 6>>)
      assert {:ok, pkt} = Packet.decode(raw)

      assert pkt.op           == 1            # BOOTREQUEST
      assert pkt.xid          == 0x11223344
      assert pkt.chaddr       == <<1, 2, 3, 4, 5, 6>>
      assert pkt.message_type == :discover
      assert pkt.class_id     == "PXEClient"
      assert pkt.client_arch  == 0x0000       # BIOS (no arch option → default)
    end

    test "decodes a PXE DISCOVER from a UEFI x64 client with arch option" do
      raw = discover_uefi_x64()
      assert {:ok, pkt} = Packet.decode(raw)

      assert pkt.message_type == :discover
      assert pkt.client_arch  == 0x0007
    end

    test "decodes a PXE DISCOVER from a UEFI ARM64 client" do
      raw = discover_uefi_arm64()
      assert {:ok, pkt} = Packet.decode(raw)

      assert pkt.client_arch == 0x000B
    end

    test "returns error for a packet too short to be valid DHCP" do
      assert {:error, :invalid_packet} = Packet.decode(<<1, 2, 3, 4>>)
    end

    test "returns error for a packet with wrong magic cookie" do
      raw = discover_bios()
      <<head::binary-size(236), _magic::binary-size(4), tail::binary>> = raw
      corrupt = head <> <<0, 0, 0, 0>> <> tail
      assert {:error, :invalid_packet} = Packet.decode(corrupt)
    end
  end

  describe "pxe_client?/1" do
    test "returns true when class_id starts with PXEClient" do
      assert {:ok, pkt} = Packet.decode(discover_bios())
      assert Packet.pxe_client?(pkt)
    end

    test "returns false when class_id is nil" do
      assert {:ok, pkt} = Packet.decode(discover_non_pxe())
      refute Packet.pxe_client?(pkt)
    end

    test "returns false for a packet struct with nil class_id" do
      pkt = %Packet{class_id: nil}
      refute Packet.pxe_client?(pkt)
    end
  end

  describe "boot_file/1" do
    test "BIOS (arch 0x0000) → undionly.kpxe" do
      assert Packet.boot_file(0x0000) == "undionly.kpxe"
    end

    test "UEFI x64 (arch 0x0007) → ipxe.efi" do
      assert Packet.boot_file(0x0007) == "ipxe.efi"
    end

    test "UEFI ARM64 (arch 0x000B) → arm64-efi/snponly.efi" do
      assert Packet.boot_file(0x000B) == "arm64-efi/snponly.efi"
    end

    test "unknown arch falls back to undionly.kpxe" do
      assert Packet.boot_file(0xFFFF) == "undionly.kpxe"
    end
  end

  describe "encode_offer/2" do
    setup do
      {:ok, req} = Packet.decode(discover_bios())
      server_ip = "192.168.100.1"
      offer = Packet.encode_offer(req, server_ip)
      {:ok, req: req, offer: offer, server_ip: server_ip}
    end

    test "response is a BOOTREPLY (op=2)", %{offer: offer} do
      <<op::8, _rest::binary>> = offer
      assert op == 2
    end

    test "echoes the client's XID", %{req: req, offer: offer} do
      <<_::binary-size(4), xid::32, _::binary>> = offer
      assert xid == req.xid
    end

    test "sets siaddr to the TFTP server IP", %{offer: offer} do
      # siaddr is at byte offset 20 (after op,htype,hlen,hops,xid,secs,flags,ciaddr,yiaddr)
      <<_::binary-size(20), siaddr::binary-size(4), _::binary>> = offer
      assert siaddr == <<192, 168, 100, 1>>
    end

    test "option 53 (message type) is OFFER (2)", %{offer: offer} do
      assert get_option(offer, 53) == <<2>>
    end

    test "option 54 (server identifier) is the TFTP host IP", %{offer: offer} do
      assert get_option(offer, 54) == <<192, 168, 100, 1>>
    end

    test "option 60 (class identifier) is PXEClient", %{offer: offer} do
      assert get_option(offer, 60) == "PXEClient"
    end

    test "option 66 (TFTP server name) is the server IP string", %{offer: offer, server_ip: ip} do
      assert get_option(offer, 66) == ip
    end

    test "option 67 (boot file) is undionly.kpxe for BIOS client", %{offer: offer} do
      assert get_option(offer, 67) == "undionly.kpxe"
    end

    test "option 67 is ipxe.efi for UEFI x64 client" do
      {:ok, req} = Packet.decode(discover_uefi_x64())
      offer = Packet.encode_offer(req, "10.0.0.1")
      assert get_option(offer, 67) == "ipxe.efi"
    end

    test "option 67 is arm64-efi/snponly.efi for UEFI ARM64 client" do
      {:ok, req} = Packet.decode(discover_uefi_arm64())
      offer = Packet.encode_offer(req, "10.0.0.1")
      assert get_option(offer, 67) == "arm64-efi/snponly.efi"
    end

    test "the encoded OFFER is itself decodable" do
      {:ok, req} = Packet.decode(discover_bios())
      offer = Packet.encode_offer(req, "10.0.0.1")
      assert {:ok, decoded} = Packet.decode(offer)
      assert decoded.op == 2
    end
  end

  describe "encode_ack/2" do
    test "option 53 is ACK (5)" do
      {:ok, req} = Packet.decode(request_for(<<10, 0, 0, 1>>))
      ack = Packet.encode_ack(req, "10.0.0.1")
      assert get_option(ack, 53) == <<5>>
    end

    test "option 54 matches the server_ip argument" do
      {:ok, req} = Packet.decode(request_for(<<10, 1, 2, 3>>))
      ack = Packet.encode_ack(req, "10.1.2.3")
      assert get_option(ack, 54) == <<10, 1, 2, 3>>
    end
  end

  describe "ip_to_bin/1" do
    test "converts a 4-tuple" do
      assert Packet.ip_to_bin({192, 168, 1, 1}) == <<192, 168, 1, 1>>
    end

    test "converts a dotted-decimal string" do
      assert Packet.ip_to_bin("10.0.0.1") == <<10, 0, 0, 1>>
    end
  end
end
