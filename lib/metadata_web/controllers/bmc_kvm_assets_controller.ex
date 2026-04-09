defmodule MetadataWeb.BmcKvmAssetsController do
  @moduledoc """
  Proxies HTML5 KVM viewer assets from BMCs through Phoenix.

  Both ASRock and Supermicro BMCs serve their own HTML5 KVM viewers that load
  JS, CSS, and images from the BMC's HTTPS interface.  To embed them in our
  app we serve these assets through Phoenix so the browser stays on the same
  origin and WebSocket connections route through our `BmcVncProxyHandler`.

  Routes:

      GET /bmc/kvm-assets/:token/viewer.html   ... patched ASRock viewer page
      GET /bmc/kvm-assets/:token/bootstrap      ... patched Supermicro bootstrap page
      GET /bmc/kvm-assets/:token/*path          ... passthrough proxy for JS/CSS/images

  The `:token` segment doubles as authentication: it maps to a session in
  `BmcVncSessions` which holds the BMC host and cookies.
  """

  use MetadataWeb, :controller

  alias Metadata.BmcVncSessions

  @recv_timeout 15_000

  # ---------------------------------------------------------------------------
  # Actions
  # ---------------------------------------------------------------------------

  @doc "Serve viewer.html with WebSocket URL rewritten to point at Phoenix."
  @spec viewer(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def viewer(conn, %{"token" => token}) do
    with {:ok, session} <- BmcVncSessions.get(token),
         {:ok, html} <- fetch_asset(session, "/viewer.html") do
      patched = patch_viewer_html(html, token, session)

      conn
      |> put_resp_content_type("text/html")
      # Store the token in a cookie so that tokenless_asset can find it
      # even after Backbone.js pushState changes the URL to /viewer.html
      # (which strips the token from the Referer header).
      |> put_resp_cookie("bmc_kvm_token", token,
        http_only: true,
        same_site: "Strict",
        path: "/",
        max_age: 3600
      )
      |> send_resp(200, patched)
    else
      :error -> send_resp(conn, 404, "Session expired")
      {:error, reason} -> send_resp(conn, 502, "Asset fetch failed: #{reason}")
    end
  end

  @doc "Serve Supermicro ATEN bootstrap page with asset URLs and WebSocket rewritten."
  @spec bootstrap(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def bootstrap(conn, %{"token" => token}) do
    with {:ok, session} <- BmcVncSessions.get(token),
         {:ok, html} <-
           fetch_asset(session, "/cgi/url_redirect.cgi?url_name=man_ikvm_html5_bootstrap") do
      patched = patch_supermicro_bootstrap(html, token)

      conn
      |> put_resp_content_type("text/html")
      |> send_resp(200, patched)
    else
      :error -> send_resp(conn, 404, "Session expired")
      {:error, reason} -> send_resp(conn, 502, "Bootstrap fetch failed: #{reason}")
    end
  end

  @doc """
  Referer-based fallback for un-prefixed asset paths.

  The AMI H5Viewer fetches template files via hardcoded absolute paths such as
  `/app/templates/layouts/main.html`.  When the client-side XHR override fails
  to prefix these with the proxy token (e.g. because `viewer.min.js` wraps the
  XHR constructor before our hook runs), the requests arrive at Phoenix without
  a token.

  This action extracts the token from the `Referer` header (which the browser
  sets to the viewer iframe URL, `…/bmc/kvm-assets/<token>/viewer.html`) and
  proxies the asset from the BMC exactly as `asset/2` does.  It covers any
  path segment ... `/app/*`, `/libs/*`, `/img/*`, etc.
  """
  @spec tokenless_asset(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def tokenless_asset(conn, _params) do
    require Logger
    # Use the full request path so the proxy fetches exactly what the viewer
    # asked for (e.g. /app/templates/layouts/main.html) ... the route wildcard
    # strips the leading segment, so we cannot reconstruct the path from
    # path_parts without knowing which route matched.
    asset_path = conn.request_path

    # Try to extract the token from two sources:
    # 1. Referer header (works when pushState hasn't changed the URL)
    # 2. bmc_kvm_token cookie (works after Backbone.js pushState to /viewer.html)
    ref_token = extract_token_from_referer(conn)
    cookie_token = extract_token_from_cookie(conn)
    token = ref_token || cookie_token

    Logger.debug(
      "BmcKvmAssets.tokenless_asset: #{asset_path} " <>
        "ref_token=#{ref_token || "nil"} cookie_token=#{cookie_token || "nil"}"
    )

    with token when is_binary(token) <- token,
         {:ok, session} <- BmcVncSessions.get(token),
         {:ok, body} <- fetch_asset(session, asset_path) do
      content_type = MIME.from_path(asset_path)

      conn
      |> put_resp_content_type(content_type)
      |> send_resp(200, body)
    else
      :error ->
        send_resp(conn, 404, "Session expired")

      {:error, reason} ->
        Logger.debug(
          "BmcKvmAssets.tokenless_asset: 502 #{conn.request_path} reason=#{reason}"
        )

        send_resp(conn, 502, "Asset fetch failed: #{reason}")

      nil ->
        Logger.debug(
          "BmcKvmAssets.tokenless_asset: 404 #{conn.request_path} (no token)"
        )

        send_resp(conn, 404, "Not found")
    end
  end

  @doc "Passthrough proxy for any asset the viewer page requests."
  @spec asset(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def asset(conn, %{"token" => token, "path" => path_parts}) do
    asset_path = "/" <> Enum.join(path_parts, "/")

    with {:ok, session} <- BmcVncSessions.get(token),
         {:ok, body} <- fetch_asset(session, asset_path) do
      content_type = MIME.from_path(asset_path)
      # CSS files served from /bmc/kvm-assets/TOKEN/foo.css contain relative
      # font paths like url(../fonts/X) which the browser resolves to
      # /bmc/kvm-assets/fonts/X ... losing the token.  Rewrite them in place.
      body = if String.ends_with?(asset_path, ".css"), do: rewrite_css_urls(body, token), else: body

      conn
      |> put_resp_content_type(content_type)
      |> send_resp(200, body)
    else
      :error -> send_resp(conn, 404, "Session expired")
      {:error, reason} -> send_resp(conn, 502, "Asset fetch failed: #{reason}")
    end
  end

  @doc """
  Proxy API calls from the ASRock viewer JS to the BMC.

  The viewer's JavaScript makes XHR requests to `/api/*` endpoints (e.g.
  `/api/kvm/token`). We intercept these via the injected fetch override in
  `patch_viewer_html/2` and route them through this action with the correct
  QSESSIONID + CSRF credentials.
  """
  @spec api_proxy(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def api_proxy(conn, %{"token" => token, "path" => path_parts}) do
    api_path = "/api/" <> Enum.join(path_parts, "/")

    with {:ok, session} <- BmcVncSessions.get(token) do
      # Forward the request method and body to the BMC
      method = conn.method |> String.downcase() |> String.to_existing_atom()
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      url = String.to_charlist("https://#{session.host}#{api_path}")
      headers = api_auth_headers(session) ++ [{~c"Accept-Encoding", ~c"identity"}]

      result =
        case method do
          :get ->
            :httpc.request(:get, {url, headers}, [ssl: ssl_opts(), timeout: @recv_timeout], [])

          _ ->
            content_type =
              case Plug.Conn.get_req_header(conn, "content-type") do
                [ct | _] -> String.to_charlist(ct)
                _ -> ~c"application/json"
              end

            :httpc.request(
              method,
              {url, headers, content_type, body},
              [ssl: ssl_opts(), timeout: @recv_timeout],
              []
            )
        end

      case result do
        {:ok, {{_, status, _}, resp_headers, resp_body}} ->
          raw = IO.iodata_to_binary(resp_body)
          decoded = maybe_gunzip(raw, resp_headers)

          resp_ct =
            Enum.find_value(resp_headers, "application/json", fn {k, v} ->
              if String.downcase(List.to_string(k)) == "content-type" do
                List.to_string(v)
              end
            end)

          conn
          |> put_resp_content_type(resp_ct)
          |> send_resp(status, decoded)

        {:error, reason} ->
          conn |> send_resp(502, "API proxy failed: #{inspect(reason)}")
      end
    else
      :error -> send_resp(conn, 404, "Session expired")
    end
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  # Extract the BMC KVM session token from the Referer header.
  # The Referer should look like: .../bmc/kvm-assets/TOKEN/viewer.html
  @spec extract_token_from_referer(Plug.Conn.t()) :: String.t() | nil
  defp extract_token_from_referer(conn) do
    with [referer] <- get_req_header(conn, "referer"),
         %URI{path: ref_path} when is_binary(ref_path) <- URI.parse(referer),
         ["", "bmc", "kvm-assets", token | _] <- String.split(ref_path, "/") do
      token
    else
      _ -> nil
    end
  end

  # Extract the BMC KVM session token from the bmc_kvm_token cookie.
  # Set by viewer/2 when serving the viewer page, survives Backbone.js pushState.
  @spec extract_token_from_cookie(Plug.Conn.t()) :: String.t() | nil
  defp extract_token_from_cookie(conn) do
    conn = Plug.Conn.fetch_cookies(conn)

    case conn.cookies["bmc_kvm_token"] do
      token when is_binary(token) and token != "" -> token
      _ -> nil
    end
  end

  @spec fetch_asset(map(), String.t()) :: {:ok, binary()} | {:error, String.t()}
  defp fetch_asset(session, path) do
    url = String.to_charlist("https://#{session.host}#{path}")
    headers = auth_headers(session) ++ [{~c"Accept-Encoding", ~c"identity"}]

    case :httpc.request(:get, {url, headers}, [ssl: ssl_opts(), timeout: @recv_timeout], []) do
      {:ok, {{_, status, _}, resp_headers, body}} when status in 200..299 ->
        raw = IO.iodata_to_binary(body)
        {:ok, maybe_gunzip(raw, resp_headers)}

      {:ok, {{_, status, _}, _, _}} ->
        {:error, "HTTP #{status}"}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  end

  # Decompress the response body when the BMC ignores Accept-Encoding: identity
  # and sends gzip anyway (ASRock Rack BMCs do this).
  @spec maybe_gunzip(binary(), [{charlist(), charlist()}]) :: binary()
  defp maybe_gunzip(body, headers) do
    gzipped? =
      Enum.any?(headers, fn {k, v} ->
        String.downcase(List.to_string(k)) == "content-encoding" and
          String.downcase(List.to_string(v)) =~ "gzip"
      end)

    if gzipped?, do: :zlib.gunzip(body), else: body
  end

  # Auth headers for ASRock /api/* calls: QSESSIONID cookie + X-CSRFTOKEN header.
  # Used by the API proxy action for /api/kvm/token etc.
  @spec api_auth_headers(map()) :: [{charlist(), charlist()}]
  defp api_auth_headers(%{cookies: cookies, csrf_token: csrf})
       when is_binary(cookies) and cookies != "" and is_binary(csrf) and csrf != "" do
    [
      {~c"Cookie", String.to_charlist(cookies)},
      {~c"X-CSRFTOKEN", String.to_charlist(csrf)},
      {~c"User-Agent", ~c"Mozilla/5.0"}
    ]
  end

  defp api_auth_headers(session), do: auth_headers(session)

  # ASRock dual-auth ... send both X-Auth-Token AND QSESSIONID cookie.
  # The Redfish token alone works for the viewer page and static JS/CSS,
  # but the BMC requires the QSESSIONID cookie for /app/templates/* and
  # other paths served by the web UI backend.
  @spec auth_headers(map()) :: [{charlist(), charlist()}]
  defp auth_headers(%{auth_token: token, cookies: cookies})
       when is_binary(token) and token != "" and is_binary(cookies) and cookies != "" do
    [
      {~c"X-Auth-Token", String.to_charlist(token)},
      {~c"Cookie", String.to_charlist(cookies)},
      {~c"User-Agent", ~c"Mozilla/5.0"}
    ]
  end

  # Redfish token only (no web session cookies)
  defp auth_headers(%{auth_token: token}) when is_binary(token) and token != "" do
    [
      {~c"X-Auth-Token", String.to_charlist(token)},
      {~c"User-Agent", ~c"Mozilla/5.0"}
    ]
  end

  # Supermicro / fallback ... use cookies
  defp auth_headers(%{cookies: cookies}) when is_binary(cookies) do
    [
      {~c"Cookie", String.to_charlist(cookies)},
      {~c"User-Agent", ~c"Mozilla/5.0"}
    ]
  end

  defp auth_headers(_) do
    [{~c"User-Agent", ~c"Mozilla/5.0"}]
  end

  # Rewrite ASRock viewer.html:
  #
  # 1. Absolute asset paths (`/viewer.min.css`, `/viewer.min.js`, `/libs/...`)
  #    are rewritten to route through our proxy at `/bmc/kvm-assets/TOKEN/...`
  # 2. WebSocket constructor override redirects `/kvm` → `/bmc/vnc/ws/TOKEN`
  # 3. Fetch/XHR override routes `/api/*` calls through our API proxy action
  #    which attaches QSESSIONID + CSRF credentials (the browser doesn't have
  #    the BMC's cookies, so the JS can't call the BMC directly)
  @spec patch_viewer_html(binary(), String.t(), map()) :: binary()
  defp patch_viewer_html(html, token, session) do
    base = "/bmc/kvm-assets/#{token}"
    ws_path = "/bmc/vnc/ws/#{token}"
    api_base = "/bmc/kvm-api/#{token}"
    privilege = Map.get(session, :privilege, 4)

    hook_script = """
    <script>
    // --- Isolate sessionStorage ---
    // AMI H5Viewer stores a "launched" flag in sessionStorage on first load.
    // If it finds the flag already set on a subsequent load (same browser tab,
    // same origin, but a new token/iframe src), it shows
    // "H5Viewer window is reloaded. Kindly relaunch H5Viewer" and refuses to
    // start. This happens whenever the KVM card is closed and reopened because
    // a new token generates a new iframe src, but sessionStorage persists
    // within the same tab across same-origin navigations.
    //
    // Fix: give the viewer its own isolated in-memory sessionStorage so it
    // always sees a fresh session, regardless of what the real sessionStorage
    // contains from previous loads.
    (function() {
      var _s = {};
      var _stub = {
        getItem:    function(k)    { return Object.prototype.hasOwnProperty.call(_s, k) ? _s[k] : null; },
        setItem:    function(k, v) { _s[k] = String(v); },
        removeItem: function(k)    { delete _s[k]; },
        clear:      function()     { _s = {}; },
        key:        function(i)    { return Object.keys(_s)[i] || null; },
        get length()               { return Object.keys(_s).length; }
      };
      try {
        Object.defineProperty(window, 'sessionStorage', { configurable: true, get: function() { return _stub; } });
      } catch(e) {}
    })();

    // --- Stub window.opener ---
    // The viewer is normally opened as a popup from the BMC's main UI.
    // window.opener.CONSTANTS, privilege_id, kvm_access, and vmedia_access
    // are read during initialization. We provide them since we embed the
    // viewer in an iframe with no opener.
    window.opener = {
      CONSTANTS: {
        CALLBACK: 1, USER: 2, OPERATOR: 3, ADMIN: 4, OEM: 5,
        FIXED_USER_COUNT: 2,
        KVM_SESS_RECON_FLG: true,
        CD_SERVER_APP_FLAG: false,
        VMEDIA_MAX_COUNT_FLAG: false,
        HOST_CURSOR_ENABLED_FLAG: false
      },
      privilege_id: #{privilege},
      kvm_access: 1,
      vmedia_access: 1,
      $: function() { return { removeAttr: function(){}, attr: function(){} }; }
    };
    // Also set window-level CONSTANTS (the JS sets this itself, but having
    // it before the script loads prevents race conditions)
    window.CONSTANTS = window.opener.CONSTANTS;

    // --- Inject pre-fetched KVM session info ---
    // The viewer normally fetches GET /api/kvm/token during init to get the KVM
    // token and session data. We pre-fetch this during session creation and
    // inject it here so the viewer has it immediately. The viewer reads from
    // window.session_info which contains: token, session (QSESSIONID), client_ip,
    // server_ip.
    #{build_session_info_injection(session)}

    // Debug flag ... set window.__kvmDebug = true in the browser console to
    // enable verbose KVM protocol and proxy logging.
    window.__kvmDebug = false;
    function __kvmLog() { if (window.__kvmDebug) console.log.apply(console, arguments); }

    // --- KVM protocol monitor ---
    // Instrument the entire video pipeline: WS messages → CMD parsing → video
    // decode → canvas repaint. Log queue depths and frame counts so we can
    // see exactly where data stalls.
    (function() {
      var CMD_NAMES = {
        1:'HID',2:'SET_BW',3:'SET_FPS',4:'PAUSE',5:'REFRESH',6:'RESUME',
        7:'SET_COMPRESS',8:'STOP_SESSION',9:'BLANK',10:'MOUSE_MODE',
        11:'GET_FULL',12:'ENC_ON',13:'ENC_OFF',14:'ENC_STATUS',
        15:'INIT_ENC',16:'BW_REQ',17:'BW_RESP',18:'VALIDATE',
        19:'VALIDATED',20:'KBD_LED',21:'WEB_TOKEN',22:'MAX_SESS',
        23:'CONN_ALLOWED',24:'MEDIA_STATE',25:'VIDEO_PKT',
        26:'PREVIEWER',27:'PREVIEW_CAP',28:'MOUSE_SET',
        32:'KVM_SHARE',33:'SOCK_STATUS',34:'POWER_STATUS',
        35:'POWER_REQ',36:'POWER_RESP',37:'SERVICE_INFO',
        38:'MEDIA_INFO',39:'ACTIVE_CLIENTS',40:'GET_MACRO',
        41:'SET_MACRO',48:'IPMI_REQ',49:'IPMI_RESP',
        50:'SET_MASTER',51:'DISP_LOCK',52:'DISP_CTRL',
        53:'MEDIA_LIC',54:'KVM_DISC',55:'KBD_LANG',
        56:'MEDIA_FREE',57:'KEEPALIVE',58:'CONN_COMPLETE',
        59:'CONN_FAILED',60:'FPS_DIFF',61:'KBD_QUEUE'
      };
      window.__kvmStats = {
        wsMsgCount: 0, wsMsgBytes: 0,
        cmdCounts: {}, videoPkts: 0, videoBytes: 0,
        framesReceived: 0, framesDecoded: 0, framesDrawn: 0,
        workerPostCount: 0, workerMsgCount: 0,
        lastLogTime: Date.now(), errors: []
      };
      // Periodic stats dump ... always on for operational telemetry
      setInterval(function() {
        var s = window.__kvmStats;
        var elapsed = ((Date.now() - s.lastLogTime) / 1000).toFixed(1);
        var topCmds = Object.keys(s.cmdCounts).sort(function(a,b){return s.cmdCounts[b]-s.cmdCounts[a]}).slice(0,8).map(function(k){return (CMD_NAMES[k]||k)+'='+s.cmdCounts[k]}).join(' ');
        console.log('[KVM Stats] ' + elapsed + 's | ws:' + s.wsMsgCount + '/' + (s.wsMsgBytes/1024).toFixed(0) + 'KB | video:' + s.videoPkts + 'pkts/' + (s.videoBytes/1024).toFixed(0) + 'KB | frames recv:' + s.framesReceived + ' decode:' + s.framesDecoded + ' draw:' + s.framesDrawn + ' | worker post:' + s.workerPostCount + ' msg:' + s.workerMsgCount + ' | cmds: ' + topCmds);
        if (s.errors.length > 0) {
          console.warn('[KVM Errors]', s.errors.slice(-5));
          s.errors = [];
        }
        // Viewer state: queue depths, backpressure, buffer positions
        if (window._video) {
          var sock = window._video.sock;
          console.log('[KVM State] running:' + window._video.running + ' stopped:' + window._video.stopped + ' validated:' + (sock ? sock.validated : '?') + ' startReadRunning:' + (sock ? sock.startReadRunning : '?') + ' pauseRead:' + (sock ? sock.pauseRead : '?') + ' wsReady:' + (sock && sock.ws ? sock.ws.readyState : '?') + ' bufLen:' + (sock && sock.nwBuffer ? sock.nwBuffer.byteLength : '?') + ' pos:' + (sock ? sock.pos : '?') + ' prevComplete:' + (sock ? sock.prev_complete : '?') + ' reconnecting:' + (sock ? sock.is_reconnecting : '?'));
        }
        s.lastLogTime = Date.now();
      }, 3000);
      window.__CMD_NAMES = CMD_NAMES;
    })();

    // --- Video rendering loop watchdog ---
    // The viewer's startRead() processes all buffered data in a synchronous
    // for(;;) loop, then sets startReadRunning = false so the next onmessage
    // can restart it. BUT ... if the loop exits via an early return (e.g.
    // video.running is false on the first call, or an exception escapes),
    // startReadRunning stays true forever and no more data is processed.
    //
    // This watchdog detects the stall condition (data in buffer, loop not
    // running) and kicks it back to life.
    (function() {
      setInterval(function() {
        if (!window._video || !window._video.sock) return;
        var s = window._video.sock;
        // Condition: startReadRunning is true (loop thinks it's running),
        // but there IS unread data in the buffer (byteLength > pos + 8)
        if (s.startReadRunning && s.nwBuffer && s.nwBuffer.byteLength > s.pos + 8) {
          __kvmLog('[KVM Watchdog] startReadRunning stuck with ' +
            (s.nwBuffer.byteLength - s.pos) + 'B unread ... restarting read loop');
          s.startReadRunning = false;
          try { s.startRead.call(s); } catch(e) {
            console.error('[KVM Watchdog] startRead threw:', e);
          }
        }
        // Also guard: if video.running is false after validation, force it true.
        // The viewer sets running=true in sendValidateVideoSessionPkt, but if
        // that was missed (race condition), video stalls.
        if (s.validated === 1 && window._video.running === false &&
            window._video.stopped === false) {
          __kvmLog('[KVM Watchdog] validated but not running ... forcing running=true');
          window._video.running = true;
        }
      }, 200);
    })();

    // --- Instrument decode Worker ---
    // Wrap Worker constructor to intercept postMessage/onmessage for the
    // decode_worker specifically, so we can trace frame decode requests.
    (function() {
      var OrigWorker = window.Worker;
      window.__OrigWorker = OrigWorker;  // keep ref for non-instrumented use
      window.Worker = function(url, opts) {
        var rw = typeof __rewriteUrl === 'function' ? __rewriteUrl(url) : url;
        __kvmLog('[BmcProxy] Worker new:', url, '→', rw);
        var w = new OrigWorker(rw, opts);
        var isDecodeWorker = url.indexOf('decode_worker') !== -1;
        if (isDecodeWorker) {
          var origPostMessage = w.postMessage.bind(w);
          w.postMessage = function(msg) {
            window.__kvmStats.workerPostCount++;
            if (window.__kvmDebug && msg && msg.header) {
              console.log('[KVM decode→worker] frame ' + window.__kvmStats.workerPostCount + ': ' +
                msg.header.SourceModeInfo.X + 'x' + msg.header.SourceModeInfo.Y +
                ' compress:' + msg.header.CompressData.CompressSize +
                ' jpeg:' + msg.header.FrameHeader.JPEGTableSelector +
                ' mode420:' + msg.header.Mode420);
            } else if (window.__kvmDebug && msg && msg.cmd) {
              console.log('[KVM decode→worker] cmd:', msg.cmd);
            }
            return origPostMessage(msg);
          };
          // Instrument worker messages using addEventListener (non-destructive).
          // Same reasoning as WebSocket: Object.defineProperty on onmessage
          // shadows the native property and breaks message delivery.
          w.addEventListener('message', function(evt) {
            window.__kvmStats.workerMsgCount++;
            if (evt.data && evt.data.cmd === 'draw') {
              window.__kvmStats.framesDrawn++;
              if (window.__kvmDebug && (window.__kvmStats.framesDrawn <= 3 || window.__kvmStats.framesDrawn % 30 === 0)) {
                console.log('[KVM worker→draw] frame ' + window.__kvmStats.framesDrawn);
              }
            } else if (evt.data && evt.data.cmd === 'exception') {
              console.error('[KVM worker EXCEPTION]', evt.data);
              window.__kvmStats.errors.push('worker:' + JSON.stringify(evt.data).slice(0, 200));
            } else if (window.__kvmDebug && evt.data && evt.data.cmd) {
              console.log('[KVM worker→viewer] cmd:', evt.data.cmd);
            }
          });
          w.addEventListener('error', function(e) {
            console.error('[KVM decode_worker ERROR]', e.message, e.filename, e.lineno);
            window.__kvmStats.errors.push('worker_error:' + e.message);
          });
        }
        return w;
      };
      window.Worker.prototype = OrigWorker.prototype;
    })();

    // --- WebSocket override: /kvm → proxy path ---
    (function() {
      var OrigWS = window.WebSocket;
      window.WebSocket = function(url, protocols) {
        var origUrl = url;
        try {
          var u = new URL(url, window.location.origin);
          u.pathname = '#{ws_path}';
          url = u.toString();
        } catch(e) {}
        __kvmLog('[BmcProxy] WS new:', origUrl, '→', url);
        var ws = new OrigWS(url, protocols);
        ws.addEventListener('open',  function()  { __kvmLog('[BmcProxy] WS open:', url); });
        ws.addEventListener('close', function(e) { console.log('[BmcProxy] WS close: code='+e.code, 'clean='+e.wasClean); });
        ws.addEventListener('error', function(e) { console.warn('[BmcProxy] WS error:', url, e); });
        // Instrument message flow using addEventListener (non-destructive).
        // IMPORTANT: Do NOT use Object.defineProperty on ws.onmessage ... it
        // shadows the native WebSocket property and prevents the viewer from
        // receiving any messages. addEventListener runs alongside onmessage.
        ws.addEventListener('message', function(evt) {
          var s = window.__kvmStats;
          s.wsMsgCount++;
          var len = evt.data ? (evt.data.byteLength || evt.data.length || 0) : 0;
          s.wsMsgBytes += len;
          // Parse CMD type from first 2 bytes if binary
          if (evt.data instanceof ArrayBuffer && len >= 8) {
            var dv = new DataView(evt.data);
            var cmd = dv.getUint16(0, true);
            var pktSize = dv.getUint32(2, true);
            var status = dv.getUint16(6, true);
            s.cmdCounts[cmd] = (s.cmdCounts[cmd] || 0) + 1;
            if (cmd === 25) {
              s.videoPkts++;
              s.videoBytes += len;
            }
            // Log non-video commands and first few video packets (debug-only)
            if (window.__kvmDebug) {
              var name = window.__CMD_NAMES[cmd] || ('CMD_' + cmd);
              if (cmd !== 25 && cmd !== 57) {
                console.log('[KVM WS←BMC] ' + name + '(' + cmd + ') size=' + pktSize + ' status=' + status + ' total=' + len + 'B');
              } else if (cmd === 25 && s.videoPkts <= 5) {
                console.log('[KVM WS←BMC] VIDEO_PKT #' + s.videoPkts + ' size=' + pktSize + ' total=' + len + 'B');
              }
            }
          }
        });
        return ws;
      };
      window.WebSocket.prototype = OrigWS.prototype;
      window.WebSocket.CONNECTING = OrigWS.CONNECTING;
      window.WebSocket.OPEN       = OrigWS.OPEN;
      window.WebSocket.CLOSING    = OrigWS.CLOSING;
      window.WebSocket.CLOSED     = OrigWS.CLOSED;
    })();

    // --- Rewrite absolute paths in fetch/XHR/Worker ---
    // The viewer JS makes requests to many absolute paths on the BMC:
    //   /api/*                    → API proxy (QSESSIONID + CSRF auth)
    //   /app/templates/*, /libs/* → asset proxy (X-Auth-Token auth)
    // We intercept ALL absolute paths that aren't already our /bmc/ routes.
    //
    // viewer.min.js sometimes constructs full absolute URLs (http://host/path)
    // before passing them to $.ajax / fetch ... we strip the origin first.
    function __rewriteUrl(url) {
      if (typeof url !== 'string') return url;
      // Already our proxy path ... leave alone
      if (url.indexOf('/bmc/') === 0) return url;
      // Relative path (./foo or ../foo) → normalise to root-relative and recurse
      if (url.indexOf('./') === 0 || url.indexOf('../') === 0) {
        try {
          var resolved = new URL(url, window.location.href).pathname;
          return __rewriteUrl(resolved);
        } catch(e) {}
      }
      // Full absolute URL pointing at the same origin → extract path and recurse
      if (url.indexOf('http') === 0) {
        try {
          var parsed = new URL(url);
          if (parsed.origin === window.location.origin) {
            return __rewriteUrl(parsed.pathname + parsed.search + parsed.hash);
          }
        } catch(e) {}
        // Different origin or unparseable ... leave alone
        return url;
      }
      // Root-relative path
      if (url.charAt(0) !== '/') return url;
      if (url.indexOf('/api/') === 0) {
        return '#{api_base}' + url.slice(4);              // /api/foo → /bmc/kvm-api/TOKEN/foo
      }
      return '#{base}' + url;                             // /app/foo → /bmc/kvm-assets/TOKEN/app/foo
    }

    (function() {
      var origFetch = window.fetch;
      window.fetch = function(input, init) {
        if (typeof input === 'string') {
          input = __rewriteUrl(input);
        } else if (input && input.url) {
          var rw = __rewriteUrl(input.url);
          if (rw !== input.url) input = new Request(rw, input);
        }
        return origFetch.call(this, input, init);
      };
    })();

    // --- Intercept jQuery.ajax ---
    // 1. Rewrite URLs for all ajax calls
    // 2. Intercept GET /api/kvm/token to return pre-fetched session info
    //    (the token is one-time-use; fetching a new one would invalidate ours)
    (function() {
      var waitForJQuery = setInterval(function() {
        if (typeof window.jQuery === 'undefined') return;
        clearInterval(waitForJQuery);
        var origAjax = window.jQuery.ajax;
        window.jQuery.ajax = function(urlOrSettings, settings) {
          var opts = typeof urlOrSettings === 'string'
            ? Object.assign({url: urlOrSettings}, settings || {})
            : urlOrSettings || {};
          // Intercept h5viewercfg and kvm/token fetches ... return pre-fetched data
          // so the BMC doesn't generate a new token that invalidates ours.
          var isTokenFetch = typeof opts.url === 'string' &&
            (opts.url.indexOf('/api/kvm/token') !== -1 || opts.url.indexOf('/api/settings/media/h5viewercfg') !== -1);
          if (isTokenFetch && window.__bmcKvmSessionInfo) {
            __kvmLog('[BmcProxy] Intercepting', opts.url, '... returning pre-fetched session info');
            var deferred = window.jQuery.Deferred();
            var fakeXHR = {
              status: 200,
              statusText: 'OK',
              responseJSON: window.__bmcKvmSessionInfo,
              getResponseHeader: function() { return 'application/json'; }
            };
            setTimeout(function() {
              if (opts.success) opts.success(window.__bmcKvmSessionInfo, 'success', fakeXHR);
              deferred.resolve(window.__bmcKvmSessionInfo, 'success', fakeXHR);
            }, 0);
            var promise = deferred.promise(fakeXHR);
            promise.success = promise.done;
            promise.error = promise.fail;
            return promise;
          }
          // Rewrite URL for all other ajax calls
          if (typeof opts.url === 'string') {
            opts.url = __rewriteUrl(opts.url);
          }
          return origAjax.call(this, opts);
        };
        __kvmLog('[BmcProxy] jQuery.ajax patched for URL rewriting + token interception');
      }, 50);
    })();

    // --- XMLHttpRequest override (three layers) ---
    // Layer 1: Wrap the constructor so every new instance gets a patched .open
    // Layer 2: Override prototype.open with Object.defineProperty (non-configurable)
    // Layer 3: Override prototype.send to catch anything that slipped through
    (function() {
      var nativeOpen = XMLHttpRequest.prototype.open;
      var nativeSend = XMLHttpRequest.prototype.send;

      function patchedOpen(method, url) {
        var args = Array.prototype.slice.call(arguments);
        var rw = __rewriteUrl(url);
        if (rw !== url) {
          __kvmLog('[BmcProxy] XHR rewrite:', url, '→', rw);
        }
        args[1] = rw;
        this.__bmcUrl = rw;
        this.__bmcOrigUrl = url;
        return nativeOpen.apply(this, args);
      }

      // Layer 1: Wrap constructor ... each new XHR instance gets its own .open
      var OrigXHR = window.XMLHttpRequest;
      window.XMLHttpRequest = function() {
        var xhr = new OrigXHR();
        xhr.open = patchedOpen;
        return xhr;
      };
      window.XMLHttpRequest.prototype = OrigXHR.prototype;
      window.XMLHttpRequest.UNSENT = 0;
      window.XMLHttpRequest.OPENED = 1;
      window.XMLHttpRequest.HEADERS_RECEIVED = 2;
      window.XMLHttpRequest.LOADING = 3;
      window.XMLHttpRequest.DONE = 4;

      // Layer 2: Lock prototype.open so even direct prototype calls are caught
      try {
        Object.defineProperty(OrigXHR.prototype, 'open', {
          get: function() { return patchedOpen; },
          set: function(fn) {
            __kvmLog('[BmcProxy] blocked XHR.open re-wrap attempt');
          },
          configurable: false
        });
        __kvmLog('[BmcProxy] XHR.prototype.open locked via defineProperty');
      } catch(e) {
        console.warn('[BmcProxy] defineProperty on XHR.prototype.open failed:', e.message);
        // Fallback: plain assignment
        OrigXHR.prototype.open = patchedOpen;
      }

      // Layer 3: Override send to detect any XHR where open bypassed our rewrite
      OrigXHR.prototype.send = function(body) {
        if (this.__bmcOrigUrl === undefined) {
          __kvmLog('[BmcProxy] send() bypassed our open! readyState=' + this.readyState);
        }
        return nativeSend.apply(this, arguments);
      };
    })();

    // --- Web Worker URL override ---
    // The viewer spawns Web Workers (e.g. decode_worker.js) using root-relative
    // paths like new Worker('/libs/kvm/ast/decode_worker.js').  The browser
    // fetches the worker script directly (not via XHR/fetch), so the XHR/fetch
    // overrides above do not intercept it.  We intercept the Worker constructor
    // so that worker script URLs are also rewritten through our asset proxy.
    // This also ensures that when the worker makes requests, the Referer header
    // contains the correctly token-prefixed proxy URL.
    (function() {
      if (typeof window.Worker === 'undefined') return;
      var OrigWorker = window.Worker;
      window.Worker = function(url, opts) {
        var rw = __rewriteUrl(url);
        if (rw !== url) {
          __kvmLog('[BmcProxy] Worker rewrite:', url, '→', rw);
        }
        return new OrigWorker(rw, opts);
      };
      window.Worker.prototype = OrigWorker.prototype;
    })();
    </script>
    """

    css_overrides = """
    <style>
    .remote-view { height: 800px !important; }
    </style>
    """

    html
    # Inject overrides immediately after the opening <head> tag, before any
    # other scripts or stylesheets.  Use a regex so the match is
    # case-insensitive and tolerates attributes (<head lang="en"> etc.).
    |> inject_after_head_tag(hook_script)
    |> inject_after_head_tag(css_overrides)
    # Rewrite absolute asset paths: /viewer.min.css → /bmc/kvm-assets/TOKEN/viewer.min.css
    # Handles src="/ src='/ href="/ href='/
    |> rewrite_absolute_paths(base)
  end

  # Inject `script` immediately after the opening <head> tag.
  # The match is case-insensitive and handles attributes (e.g. <head lang="en">)
  # so the injection works even when the BMC serves HTML with a non-lowercase tag.
  # Falls back to a no-op if no <head> tag is present (degenerate HTML).
  @spec inject_after_head_tag(binary(), binary()) :: binary()
  defp inject_after_head_tag(html, script) do
    case Regex.run(~r/<head[^>]*>/i, html) do
      [match] -> String.replace(html, match, match <> script, global: false)
      _ -> html
    end
  end

  # Rewrite absolute paths in HTML attributes to route through proxy.
  #
  # Handles:
  #   src="/...", href="/..."         ... standard asset paths
  #   data-main="/app/main"          ... RequireJS entry-point; if left unrewritten
  #                                    RequireJS resolves all module URLs relative
  #                                    to /app/ instead of /bmc/kvm-assets/TOKEN/app/
  #
  # Skips protocol-relative URLs (//) and data URIs.
  @spec rewrite_absolute_paths(binary(), String.t()) :: binary()
  defp rewrite_absolute_paths(html, base) do
    html
    |> String.replace(~r/(src|href|data-main)="\/(?!\/)/, "\\1=\"#{base}/")
    |> String.replace(~r/(src|href|data-main)='\/(?!\/)/, "\\1='#{base}/")
  end

  # Rewrite the Supermicro ATEN bootstrap HTML so that:
  #   1. All relative asset URLs (../js/, ../css/, ../novnc/) point through our proxy
  #   2. A WebSocket constructor override redirects connections to our proxy path
  #
  # The bootstrap page is served from /cgi/url_redirect.cgi on the BMC, so
  # relative paths like "../js/foo.js" resolve to "/js/foo.js" on the BMC.
  # We rewrite them to "/bmc/kvm-assets/TOKEN/js/foo.js" so they route through
  # our wildcard proxy handler.
  @spec patch_supermicro_bootstrap(String.t(), String.t()) :: String.t()
  defp patch_supermicro_bootstrap(html, token) do
    base = "/bmc/kvm-assets/#{token}"
    ws_path = "/bmc/vnc/ws/#{token}"

    # Script injected before all other <script> tags in the bootstrap page.
    #
    # 1. Sets INCLUDE_URI so ATEN's Util.load_scripts() resolves dynamic script
    #    paths through our asset proxy instead of relative to the page.
    # 2. Overrides WebSocket constructor to redirect connections to our proxy.
    # 3. Stubs SmcCsrfInsert ... the bootstrap page calls it at the bottom, but
    #    it references window.opener which is null inside an iframe.
    hook_script = """
    <style>
    /* Strip the BMC page down to just the VNC canvas.
       Avoid "all: unset" ... it breaks ATEN's internal layout calculations. */
    html, body { margin: 0 !important; padding: 0 !important;
                 background: #000 !important; overflow: hidden; }
    .container { margin: 0 !important; padding: 0 !important; width: auto !important; }
    .container > table { margin: 0; padding: 0; border-spacing: 0; }
    /* Hide chrome ... keep elements in DOM so ATEN JS can still bind to them */
    nav.navbar, .modal, .card, #dialog { position: absolute !important;
      left: -9999px !important; width: 1px !important; height: 1px !important;
      overflow: hidden !important; }
    /* Canvas area flush to edges */
    .jumbotron { margin: 0 !important; padding: 0 !important;
                 background: #000 !important; }
    #noVNC_container { margin: 0 !important; padding: 0 !important;
                       background: #000 !important; }
    #noVNC_canvas { display: block; cursor: default; }
    /* Hide the virtual keyboard trigger and its preceding <br> */
    .keyboardInputInitiator, .keyboardInputInitiator + br { display: none !important; }
    #noVNC_container > br { display: none !important; }
    </style>
    <script>
    // ATEN scripts use Util.get_include_uri() → INCLUDE_URI for dynamic loads
    var INCLUDE_URI = '#{base}/novnc/include/';

    // SmcCsrfInsert lives in util.js and calls window.opener.top which is
    // null inside an iframe.  We can't block util.js from declaring it
    // (that would kill the whole script), so instead we neuter
    // window.opener BEFORE util.js loads ... the real SmcCsrfInsert will
    // still run but window.opener.top won't throw because we give it a
    // safe stub.
    if (!window.opener) {
      window.opener = { top: { topmenu: { update_csrf_token: function(){} } } };
    }

    // Redirect WebSocket connections to our proxy handler
    (function() {
      var OrigWS = window.WebSocket;
      window.WebSocket = function(url, protocols) {
        try {
          var u = new URL(url, window.location.origin);
          u.pathname = '#{ws_path}';
          url = u.toString();
        } catch(e) {}
        return new OrigWS(url, protocols);
      };
      window.WebSocket.prototype = OrigWS.prototype;
      window.WebSocket.CONNECTING = OrigWS.CONNECTING;
      window.WebSocket.OPEN       = OrigWS.OPEN;
      window.WebSocket.CLOSING    = OrigWS.CLOSING;
      window.WebSocket.CLOSED     = OrigWS.CLOSED;
    })();

    // --- FBU loop fix ---
    // The ATEN client's frame loop can permanently stall when the BMC
    // sends a partial FBU response.  The incomplete data sits at the
    // front of the Websock receive queue (_rQ), blocking all subsequent
    // message processing.  Simply re-sending the FBU request doesn't
    // help because the new response data accumulates BEHIND the stuck
    // header.
    //
    // Fix: watchdog detects the stall, flushes the receive queue,
    // drops in-flight data for 200ms, then requests a fresh full frame.
    (function() {
      var waitPoll = setInterval(function() {
        if (typeof UI === 'undefined' || !UI.rfb) return;
        if (UI.rfb._rfb_state !== 'normal') return;
        clearInterval(waitPoll);

        __kvmLog('[KVM] ATEN client connected');

        // --- Focus ---
        try { UI.displayFocus(); } catch(e) {}
        var c = document.getElementById('noVNC_canvas');
        if (c) {
          c.setAttribute('tabindex', '0');
          c.focus();
          document.addEventListener('click', function() {
            c.focus();
            try { UI.displayFocus(); } catch(e) {}
          }, true);
          c.addEventListener('mouseover', function() {
            c.focus();
            try { UI.displayFocus(); } catch(e) {}
          });
        }

        var rfb = UI.rfb;
        var sock = rfb._sock;
        var fbuCount = 0;
        var lastFbuTime = Date.now();
        var fbuReqCount = 0;
        var recovering = false;

        // --- Manual redraw (panic button) ---
        // Exposed as window.kvmRedraw() so the parent frame can call it.
        // Flushes the receive queue, drops in-flight data, and requests
        // a full non-incremental frame from the BMC.
        window.kvmRedraw = function() {
          if (recovering || rfb._rfb_state !== 'normal') return;
          recovering = true;
          var savedOnMsg = sock._websocket.onmessage;
          sock._websocket.onmessage = function() {};
          sock._rQ = [];
          sock._rQi = 0;
          if (rfb._msgTimer) {
            cancelAnimationFrame(rfb._msgTimer);
            clearTimeout(rfb._msgTimer);
            rfb._msgTimer = null;
          }
          setTimeout(function() {
            sock._rQ = [];
            sock._rQi = 0;
            sock._websocket.onmessage = savedOnMsg;
            sock.send(RFB.messages.fbUpdateRequest(
              0, 0, 0, rfb._fb_width, rfb._fb_height));
            fbuReqCount++;
            recovering = false;
            __kvmLog('[KVM] manual redraw triggered');
          }, 300);
        };

        // --- Performance: fast _decode_message ---
        // ATEN's Websock._decode_message pushes bytes one at a time:
        //   for (i = 0; i < u8.length; i++) this._rQ.push(u8[i])
        // For large AST2100 frames (70+ KB), this is the bottleneck.
        // Replace with chunked push.apply ... ~10x faster.
        sock._decode_message = function(data) {
          if (this._mode === 'binary') {
            var u8 = new Uint8Array(data);
            var CHUNK = 32768;
            for (var i = 0; i < u8.length; i += CHUNK) {
              var end = Math.min(i + CHUNK, u8.length);
              Array.prototype.push.apply(
                this._rQ, Array.prototype.slice.call(u8, i, end));
            }
          } else {
            var str = data;
            for (var j = 0; j < str.length; j++)
              this._rQ.push(str.charCodeAt(j));
          }
        };

        // --- Fix render starvation ---
        // ATEN's _recv_message calls _handle_message synchronously for
        // every incoming WebSocket message.  When the screen is busy
        // (htop, etc.), messages arrive every 1-2ms ... the browser
        // processes them back-to-back and never yields to its rendering
        // pipeline.  putImageData writes pixels to the canvas buffer,
        // but the browser never composites them to the screen.
        //
        // Fix: replace the WS onmessage handler.  Decode data
        // immediately (push to rQ), but defer _handle_message to a
        // requestAnimationFrame callback.  This guarantees the browser
        // composites at least once between processing batches.
        sock._websocket.onmessage = function(e) {
          try { sock._decode_message(e.data); } catch(ex) {}
          if (!rfb._msgTimer && sock.rQlen() > 0) {
            rfb._msgTimer = requestAnimationFrame(function() {
              rfb._msgTimer = null;
              try { rfb._handle_message(); } catch(ex) {}
            });
          }
        };

        // --- Instrument _insyde_FBUReq to track requests ---
        var origFBUReq = rfb._insyde_FBUReq.bind(rfb);
        rfb._insyde_FBUReq = function() {
          fbuReqCount++;
          origFBUReq();
        };

        // --- Instrument _insyde_framebufferUpdate to track decodes ---
        var origFBUpdate = rfb._insyde_framebufferUpdate.bind(rfb);
        rfb._insyde_framebufferUpdate = function() {
          var ret = origFBUpdate();
          if (ret) {
            fbuCount++;
            lastFbuTime = Date.now();
          }
          return ret;
        };

        // --- FBU watchdog ---
        // Checks every 2s.  If no FBU decoded in the last 2s:
        //   rQ > 0  → stream desync: flush rQ, drop in-flight, re-request
        //   rQ == 0 → BMC stopped sending: just re-request
        setInterval(function() {
          if (rfb._rfb_state !== 'normal' || recovering) return;
          var elapsed = Date.now() - lastFbuTime;
          if (elapsed < 2000) return;

          var rQlen = sock.rQlen();
          __kvmLog('[KVM] watchdog: no FBU for ' + elapsed +
            'ms (fbu=' + fbuCount + ' req=' + fbuReqCount +
            ' rQ=' + rQlen + ')');

          if (rQlen > 0) {
            // Stuck data at front of receive queue.  Recovery:
            // drop incoming data for 200ms, clear rQ, re-request.
            recovering = true;
            var savedOnMsg = sock._websocket.onmessage;
            sock._websocket.onmessage = function() {};
            sock._rQ = [];
            sock._rQi = 0;
            setTimeout(function() {
              sock._rQ = [];
              sock._rQi = 0;
              sock._websocket.onmessage = savedOnMsg;
              sock.send(RFB.messages.fbUpdateRequest(
                0, 0, 0, rfb._fb_width, rfb._fb_height));
              fbuReqCount++;
              recovering = false;
              __kvmLog('[KVM] watchdog: rQ flushed, sent full FBU request');
            }, 200);
          } else {
            fbuReqCount++;
            origFBUReq();
          }
        }, 2000);

        // --- Periodic status ---
        setInterval(function() {
          console.log('[KVM Stats] fbu=' + fbuCount +
            ' req=' + fbuReqCount +
            ' rQ=' + sock.rQlen() +
            ' rQi=' + sock._rQi +
            ' recovering=' + recovering +
            ' state=' + rfb._rfb_state);
        }, 3000);

      }, 500);
    })();
    </script>
    """

    html
    # Inject our overrides before any other scripts
    |> String.replace("<head>", "<head>#{hook_script}", global: false)
    # Rewrite relative asset paths (../css/, ../js/, ../novnc/) to proxy paths.
    # The bootstrap page lives at /cgi/url_redirect.cgi on the BMC, so relative
    # "../" paths resolve to the BMC root. We rewrite them to absolute proxy URLs.
    |> String.replace(~s| src="../|, ~s| src="#{base}/|)
    |> String.replace(~s| src='../|, ~s| src='#{base}/|)
    |> String.replace(~s|href="../|, ~s|href="#{base}/|)
    |> String.replace(~s|href='../|, ~s|href='#{base}/|)
    # favicon with two levels of ..
    |> String.replace(~s|href="../../|, ~s|href="#{base}/|)
  end

  # Rewrite font URL references in CSS so that relative paths like
  # url(../fonts/X) and url(/fonts/X) resolve through the asset proxy instead
  # of dropping the token segment.  The CSS is served from
  # /bmc/kvm-assets/TOKEN/foo.css so `../fonts` resolves to
  # /bmc/kvm-assets/fonts (no token).  We make them absolute via the proxy.
  @spec rewrite_css_urls(binary(), String.t()) :: binary()
  defp rewrite_css_urls(css, token) do
    base = "/bmc/kvm-assets/#{token}"

    css
    # url(../fonts/X)  url('../fonts/X')  url("../fonts/X")
    |> String.replace(~r/url\((['"]?)\.\.\/fonts\//, "url(\\1#{base}/fonts/")
    # url(/fonts/X) ... root-relative without token
    |> String.replace(~r/url\((['"]?)\/fonts\//, "url(\\1#{base}/fonts/")
  end

  # Build JavaScript injection for pre-fetched KVM session info.
  # The viewer reads window.session_info (object) during initialization to get
  # the KVM token, QSESSIONID, client IP, and server IP.  By pre-setting these
  # before the viewer loads, we ensure the correct token is used in the
  # WebSocket auth payload.
  @spec build_session_info_injection(map()) :: String.t()
  defp build_session_info_injection(%{kvm_session_info: info, host: host})
       when is_map(info) do
    # Ensure kvm_service_status is present ... the viewer's afterRender checks
    # this before auto-clicking "Start KVM". Without it (or with value 0),
    # the toggle button is disabled and the KVM never starts.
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

  defp build_session_info_injection(_session) do
    """
    window.__bmcKvmSessionInfo = null;
    window.__bmcKvmToken = '';
    // No pre-fetched session info ... viewer will fetch via API proxy
    """
  end

  @spec ssl_opts() :: list()
  defp ssl_opts do
    [{:verify, :verify_none}, {:versions, [:"tlsv1.2", :"tlsv1.3"]}]
  end
end
