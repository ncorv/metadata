defmodule MetadataWeb.BmcSupermicro.Bootstrap do
  @moduledoc """
  Patches the Supermicro ATEN HTML5 KVM bootstrap page for embedding in Phoenix.

  The bootstrap page is fetched from `/cgi/url_redirect.cgi?url_name=man_ikvm_html5_bootstrap`
  on the BMC. It loads the ATEN noVNC-based KVM client which connects back to the
  BMC via WebSocket.

  This module injects overrides that:
  - Set `INCLUDE_URI` so ATEN's dynamic script loader resolves paths through the proxy
  - Redirect WebSocket connections through the Phoenix VNC proxy
  - Stub `window.opener` to prevent null-reference errors inside the iframe
  - Fix FBU (FrameBufferUpdate) loop stalls via a watchdog
  - Optimise the ATEN Websock receive path for large frames

  Also rewrites relative asset paths (`../css/`, `../js/`, `../novnc/`) to absolute
  proxy URLs so all resources load through the Phoenix asset proxy.
  """

  require EEx

  @external_resource Path.expand("hook.html.eex", __DIR__)

  EEx.function_from_file(
    :defp,
    :render_hook,
    Path.expand("hook.html.eex", __DIR__),
    [:base, :ws_path]
  )

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @doc """
  Patches the raw Supermicro ATEN bootstrap HTML fetched from the BMC.

  Injects the hook script at the start of `<head>` and rewrites all relative
  `../` asset paths to absolute proxy URLs.
  """
  @spec patch_html(String.t(), String.t()) :: String.t()
  def patch_html(html, token) do
    base = "/bmc/kvm-assets/#{token}"
    ws_path = "/bmc/vnc/ws/#{token}"

    hook = render_hook(base, ws_path)

    html
    |> String.replace("<head>", "<head>#{hook}", global: false)
    |> String.replace(~s| src="../|, ~s| src="#{base}/|)
    |> String.replace(~s| src='../|, ~s| src='#{base}/|)
    |> String.replace(~s|href="../|, ~s|href="#{base}/|)
    |> String.replace(~s|href='../|, ~s|href='#{base}/|)
    |> String.replace(~s|href="../../|, ~s|href="#{base}/|)
  end
end
