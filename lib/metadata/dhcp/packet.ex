defmodule Metadata.DHCP.Packet do
  @moduledoc "dhcp packet encoder/decoder, rfc 2131 + rfc 4578 pxe subset"

  # magic cookie as function to avoid binary construction ambiguity with @attr
  @magic <<99, 130, 83, 99>>
  defp magic, do: @magic

  @opt_msg_type    53
  @opt_server_id   54
  @opt_class_id    60
  @opt_client_arch 93
  @opt_tftp_server 66
  @opt_boot_file   67
  @opt_vendor_spec 43
  @opt_end        255

  @type_offer 2
  @type_ack   5

  @arch_bios      0x0000
  @arch_efi_x64   0x0007
  @arch_efi_arm64 0x000B

  defstruct [
    :op, :xid, :flags, :ciaddr, :yiaddr, :siaddr, :giaddr, :chaddr,
    :message_type, :class_id, :client_arch, :server_id,
    options: %{}
  ]

  @type t() :: %__MODULE__{
    op: non_neg_integer(),
    xid: non_neg_integer(),
    flags: non_neg_integer(),
    ciaddr: binary(),
    yiaddr: binary(),
    siaddr: binary(),
    giaddr: binary(),
    chaddr: binary(),
    message_type: atom(),
    class_id: binary() | nil,
    client_arch: non_neg_integer(),
    server_id: binary() | nil,
    options: map()
  }

  @doc false
  @spec decode(binary()) :: {:ok, t()} | {:error, :invalid_packet}
  def decode(<<
    op::8, _htype::8, hlen::8, _hops::8,
    xid::32,
    _secs::16, flags::16,
    ciaddr::binary-size(4),
    yiaddr::binary-size(4),
    siaddr::binary-size(4),
    giaddr::binary-size(4),
    chaddr_raw::binary-size(16),
    _sname::binary-size(64),
    _file::binary-size(128),
    @magic,
    options_bin::binary
  >>) do
    options = parse_options(options_bin)
    chaddr = :binary.part(chaddr_raw, 0, min(hlen, 16))

    {:ok, %__MODULE__{
      op:           op,
      xid:          xid,
      flags:        flags,
      ciaddr:       ciaddr,
      yiaddr:       yiaddr,
      siaddr:       siaddr,
      giaddr:       giaddr,
      chaddr:       chaddr,
      message_type: decode_msg_type(options[@opt_msg_type]),
      class_id:     options[@opt_class_id],
      client_arch:  decode_arch(options[@opt_client_arch]),
      server_id:    options[@opt_server_id],
      options:      options
    }}
  end

  def decode(_), do: {:error, :invalid_packet}

  @doc false
  @spec pxe_client?(t()) :: boolean()
  def pxe_client?(%__MODULE__{class_id: <<"PXEClient", _::binary>>}), do: true
  def pxe_client?(_), do: false

  @doc false
  @spec boot_file(non_neg_integer()) :: String.t()
  def boot_file(@arch_efi_x64),   do: "ipxe.efi"
  def boot_file(@arch_efi_arm64), do: "arm64-efi/snponly.efi"
  def boot_file(_),               do: "undionly.kpxe"

  @doc false
  @spec encode_offer(t(), String.t() | tuple()) :: binary()
  def encode_offer(req, server_ip) do
    encode_reply(req, @type_offer, server_ip)
  end

  @doc false
  @spec encode_ack(t(), String.t() | tuple()) :: binary()
  def encode_ack(req, server_ip) do
    encode_reply(req, @type_ack, server_ip)
  end

  @doc false
  @spec ip_bin_to_str(binary()) :: String.t() | nil
  def ip_bin_to_str(<<a, b, c, d>>), do: "#{a}.#{b}.#{c}.#{d}"
  def ip_bin_to_str(_), do: nil

  @doc false
  @spec ip_to_bin({non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()} | binary()) :: binary()
  def ip_to_bin({a, b, c, d}), do: <<a, b, c, d>>
  def ip_to_bin(s) when is_binary(s) do
    [a, b, c, d] = String.split(s, ".") |> Enum.map(&String.to_integer/1)
    <<a, b, c, d>>
  end

  # private

  defp encode_reply(req, msg_type, server_ip) do
    server_ip_bin = ip_to_bin(server_ip)
    server_ip_str = to_ip_str(server_ip)
    file          = boot_file(req.client_arch)

    opts =
      encode_opt(@opt_msg_type,    <<msg_type::8>>) <>
      encode_opt(@opt_server_id,   server_ip_bin) <>
      encode_opt(@opt_class_id,    "PXEClient") <>
      encode_opt(@opt_tftp_server, server_ip_str) <>
      encode_opt(@opt_boot_file,   file) <>
      encode_opt(@opt_vendor_spec, vendor_encap()) <>
      <<@opt_end::8>>

    chaddr = pad_bytes(req.chaddr, 16)

    <<
      2::8,                          # op: BOOTREPLY
      1::8,                          # htype: Ethernet
      byte_size(req.chaddr)::8,      # hlen
      0::8,                          # hops
      req.xid::32,                   # echo client's transaction ID
      0::16,                         # secs
      req.flags::16,                 # echo client's flags
      0::32,                         # ciaddr (proxy doesn't assign IPs)
      0::32,                         # yiaddr (ditto)
      server_ip_bin::binary,         # siaddr: next server = TFTP server
      0::32,                         # giaddr
      chaddr::binary,                # chaddr padded to 16 bytes
      0::(64 * 8),                   # sname
      0::(128 * 8),                  # file
      magic()::binary,
      opts::binary
    >>
  end

  # 0x08 = skip discovery, use boot file from opt 67 directly
  defp vendor_encap, do: <<6::8, 1::8, 0x08::8, @opt_end::8>>

  defp encode_opt(code, value) when is_binary(value) do
    <<code::8, byte_size(value)::8, value::binary>>
  end

  defp parse_options(bin, acc \\ %{})
  defp parse_options(<<>>, acc), do: acc
  defp parse_options(<<@opt_end, _::binary>>, acc), do: acc
  defp parse_options(<<0, rest::binary>>, acc), do: parse_options(rest, acc)  # PAD
  defp parse_options(<<code::8, len::8, value::binary-size(len), rest::binary>>, acc) do
    parse_options(rest, Map.put(acc, code, value))
  end
  defp parse_options(_, acc), do: acc

  defp decode_msg_type(<<t::8>>), do: msg_type_atom(t)
  defp decode_msg_type(_),        do: :unknown

  defp msg_type_atom(1), do: :discover
  defp msg_type_atom(2), do: :offer
  defp msg_type_atom(3), do: :request
  defp msg_type_atom(5), do: :ack
  defp msg_type_atom(6), do: :nak
  defp msg_type_atom(8), do: :inform
  defp msg_type_atom(_), do: :unknown

  defp decode_arch(<<arch::16>>), do: arch
  defp decode_arch(_),            do: @arch_bios

  defp pad_bytes(bin, target) when byte_size(bin) >= target,
    do: :binary.part(bin, 0, target)
  defp pad_bytes(bin, target),
    do: bin <> :binary.copy(<<0>>, target - byte_size(bin))

  defp to_ip_str({a, b, c, d}), do: "#{a}.#{b}.#{c}.#{d}"
  defp to_ip_str(s) when is_binary(s), do: s
end
