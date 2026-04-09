defmodule Metadata.Boot.Response.Fallback do
  @moduledoc "Boots local disk for unknown MACs. "

  @type t() :: %__MODULE__{}

  defstruct []

  defimpl Metadata.Boot.Response do
    def to_ipxe(_response) do
      # chain --autofree https://boot.netboot.xyz
      """
      #!ipxe
      sanboot --no-describe --drive 0x80 ||
      boot ||
      exit
      """
    end
  end
end
