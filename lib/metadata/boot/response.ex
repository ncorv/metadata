defprotocol Metadata.Boot.Response do
  @moduledoc """
  Protocol for polymorphic iPXE boot responses.

  Each response type knows how to render itself as an iPXE script string.
  The BootController builds a struct and calls `to_ipxe/1` without caring
  which variant it is.

  ## Implementations

  - `Metadata.Boot.Response.NetBoot` ... Alpine netboot for unprovisioned machines
  - `Metadata.Boot.Response.LocalBoot` ... boot from local disk (already provisioned)
  - `Metadata.Boot.Response.GateWait` ... gate held, sleep and re-chain
  - `Metadata.Boot.Response.Fallback` ... chain to netboot.xyz (unknown MAC)
  """

  @doc "Renders the boot response as an iPXE script string."
  @spec to_ipxe(t()) :: String.t()
  def to_ipxe(response)
end
