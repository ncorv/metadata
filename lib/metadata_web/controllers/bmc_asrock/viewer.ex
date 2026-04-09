defmodule MetadataWeb.BmcAsrock.Viewer do
  @moduledoc """
  Patches the ASRock HTML5 KVM viewer page for embedding in Phoenix.

  Injects JavaScript overrides that:
  - Redirect WebSocket connections through the Phoenix VNC proxy
  - Rewrite absolute API paths through the Phoenix API proxy
  - Rewrite asset paths through the Phoenix asset proxy
  - Stub `window.opener` constants required by the AMI H5Viewer
  - Isolate `sessionStorage` so the viewer always sees a fresh session
  - Inject pre-fetched KVM session info from the BMC session

  Also rewrites absolute asset `src`/`href`/`data-main` paths in the HTML
  so JS/CSS/images load through the Phoenix asset proxy.
  """

  require EEx

  @external_resource Path.expand("hook.html.eex", __DIR__)

  EEx.function_from_file(
    :defp,
    :render_hook,
    Path.expand("hook.html.eex", __DIR__),
    [:ws_path, :api_base, :base, :privilege, :session_info_js]
  )

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @doc """
  Patches the raw ASRock viewer HTML fetched from the BMC.

  Injects the hook script after `<head>` and rewrites all absolute asset
  paths to route through the Phoenix proxy at `/bmc/kvm-assets/TOKEN/...`.
  """
  @spec patch_html(binary(), String.t(), map()) :: binary()
  def patch_html(html, token, session) do
    base = "/bmc/kvm-assets/#{token}"
    ws_path = "/bmc/vnc/ws/#{token}"
    api_base = "/bmc/kvm-api/#{token}"
    privilege = Map.get(session, :privilege, 4)
    session_info_js = build_session_info_js(session)

    hook = render_hook(ws_path, api_base, base, privilege, session_info_js)

    html
    |> inject_after_head_tag(hook)
    |> rewrite_absolute_paths(base)
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  # Inject content immediately after the opening <head> tag.
  # Case-insensitive match so it works with <HEAD>, <Head lang="en">, etc.
  # Falls back to a no-op if there is no <head> tag.
  @spec inject_after_head_tag(binary(), binary()) :: binary()
  defp inject_after_head_tag(html, content) do
    case Regex.run(~r/<head[^>]*>/i, html) do
      [match] -> String.replace(html, match, match <> content, global: false)
      _ -> html
    end
  end

  # Rewrite absolute paths in HTML attributes to route through the proxy.
  # Handles src="/..", href="/..", and data-main="/.." (RequireJS entry-point).
  # Skips protocol-relative URLs (//) and data URIs.
  @spec rewrite_absolute_paths(binary(), String.t()) :: binary()
  defp rewrite_absolute_paths(html, base) do
    html
    |> String.replace(~r/(src|href|data-main)="\/(?!\/)/, "\\1=\"#{base}/")
    |> String.replace(~r/(src|href|data-main)='\/(?!\/)/, "\\1='#{base}/")
  end

  # Render the JavaScript that sets window.__bmcKvmSessionInfo and related globals.
  # When the session carries pre-fetched KVM token data, we inject it so the viewer
  # does not fetch a new token (which would invalidate the one we already hold).
  @spec build_session_info_js(map()) :: String.t()
  defp build_session_info_js(%{kvm_session_info: info, host: host}) when is_map(info) do
    enriched =
      info
      |> Map.put("server_ip", host)
      |> Map.put_new("kvm_service_status", 1)

    json = Jason.encode!(enriched)

    """
    window.__bmcKvmSessionInfo = #{json};
    window.__bmcKvmToken = window.__bmcKvmSessionInfo.token || '';
    window.session_info = window.__bmcKvmSessionInfo;
    """
  end

  defp build_session_info_js(_session) do
    """
    window.__bmcKvmSessionInfo = null;
    window.__bmcKvmToken = '';
    // No pre-fetched session info - viewer will fetch via API proxy
    """
  end
end
