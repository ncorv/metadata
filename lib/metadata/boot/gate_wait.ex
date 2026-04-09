defmodule Metadata.Boot.Response.GateWait do
  @moduledoc "Gate hold response; sleeps and re-chains to /boot/ipxe until released."

  @type t() :: %__MODULE__{mac: String.t() | nil, tftp_host: String.t() | nil, http_port: non_neg_integer() | nil}

  defstruct [:mac, :tftp_host, :http_port]

  defimpl Metadata.Boot.Response do
    def to_ipxe(%{mac: mac, tftp_host: tftp_host, http_port: http_port}) do
      """
      #!ipxe
      echo Gate held for #{mac} ... retrying in 15s
      sleep 15
      chain --autofree http://#{tftp_host}:#{http_port}/boot/ipxe?mac=#{mac}
      """
    end
  end
end
