defmodule Metadata.Boot.Response.LocalBoot do
  @moduledoc "Boot from local disk for already-provisioned machines."

  @type t() :: %__MODULE__{}

  defstruct []

  defimpl Metadata.Boot.Response do
    def to_ipxe(_response) do
      """
      #!ipxe
      sanboot --no-describe --drive 0x80 ||
      boot ||
      exit
      """
    end
  end
end
