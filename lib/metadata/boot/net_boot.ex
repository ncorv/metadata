defmodule Metadata.Boot.Response.NetBoot do
  @moduledoc "Alpine netboot response for unprovisioned machines."

  @type t() :: %__MODULE__{mac: String.t() | nil, tftp_host: String.t() | nil, http_port: non_neg_integer() | nil}

  defstruct [:mac, :tftp_host, :http_port]

  defimpl Metadata.Boot.Response do
    @alpine_version "3.21"

    def to_ipxe(%{mac: mac, tftp_host: tftp_host, http_port: http_port}) do
      alpine_version = @alpine_version

      """
      #!ipxe
      kernel http://#{tftp_host}:#{http_port}/boot/vmlinuz-lts ip=dhcp console=tty0 metadata_url=http://#{tftp_host}:#{http_port} metadata_mac=#{mac} modloop=http://#{tftp_host}:#{http_port}/boot/modloop apkovl=http://#{tftp_host}:#{http_port}/boot/metadata.apkovl.tar.gz alpine_repo=https://dl-cdn.alpinelinux.org/alpine/v#{alpine_version}/main
      initrd http://#{tftp_host}:#{http_port}/boot/initramfs-lts
      boot
      """
    end
  end
end
