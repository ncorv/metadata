defmodule Metadata.Boot do
  @moduledoc """
  Per-machine iPXE boot script generation via the `Metadata.Boot.Response` protocol.

  Each function returns a protocol-implementing struct. Call
  `Metadata.Boot.Response.to_ipxe/1` to render the iPXE script string.

  Convenience wrappers that return the rendered string directly are provided
  for backward compatibility (used by BootController and tests).
  """

  alias Metadata.Boot.Response
  alias Metadata.Boot.Response.{NetBoot, LocalBoot, GateWait, Fallback}

  @type response() :: NetBoot.t() | LocalBoot.t() | GateWait.t() | Fallback.t()

  # ── struct builders ──

  @doc "Returns a NetBoot response struct for unprovisioned machines."
  @spec net_boot(String.t(), String.t(), non_neg_integer()) :: NetBoot.t()
  def net_boot(mac, tftp_host, http_port) do
    %NetBoot{mac: mac, tftp_host: tftp_host, http_port: http_port}
  end

  @doc "Returns a LocalBoot response struct for already-provisioned machines."
  @spec local_boot() :: LocalBoot.t()
  def local_boot, do: %LocalBoot{}

  @doc "Returns a GateWait response struct for held gates."
  @spec gate_wait(String.t(), String.t(), non_neg_integer()) :: GateWait.t()
  def gate_wait(mac, tftp_host, http_port) do
    %GateWait{mac: mac, tftp_host: tftp_host, http_port: http_port}
  end

  @doc "Returns a Fallback response struct for unknown MACs (boots local disk)."
  @spec fallback() :: Fallback.t()
  def fallback, do: %Fallback{}

  # ── convenience string renderers (backward-compatible) ──

  @doc "Alpine netboot script for unprovisioned machines."
  @spec ipxe_script(String.t(), String.t(), non_neg_integer()) :: String.t()
  def ipxe_script(mac, tftp_host, http_port) do
    Response.to_ipxe(net_boot(mac, tftp_host, http_port))
  end

  @doc "Boots local disk for unknown MACs."
  @spec fallback_ipxe_script() :: String.t()
  def fallback_ipxe_script do
    Response.to_ipxe(fallback())
  end

  @doc "Boots local disk for already-provisioned machines."
  @spec local_boot_script() :: String.t()
  def local_boot_script do
    Response.to_ipxe(local_boot())
  end

  @doc "Gate hold script ... sleeps and re-chains to /boot/ipxe until the gate is released."
  @spec ipxe_wait_script(String.t(), String.t(), non_neg_integer()) :: String.t()
  def ipxe_wait_script(mac, tftp_host, http_port) do
    Response.to_ipxe(gate_wait(mac, tftp_host, http_port))
  end
end
