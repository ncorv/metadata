defmodule Metadata.BMC.KvmSession do
  @moduledoc """
  Creates authenticated KVM sessions on BMC management controllers.

  Dispatches on the `bmc_vendor` field of the bare metal record to use the
  correct vendor-specific login flow. No auto-detection ... the operator must
  set the vendor when adding the host.

  ## Supermicro flow

    1. POST form-encoded to `https://HOST/cgi/login.cgi` with `name` / `pwd`
    2. Extract `SID` cookie from the Set-Cookie response headers
    3. GET `https://HOST/cgi/url_redirect.cgi?url_name=man_ikvm_html5_bootstrap`
       with the SID cookie to fetch the noVNC bootstrap page
    4. Extract the `entry_value` hidden input token via regex

  The browser then loads noVNC in an iframe whose WebSocket path is proxied
  through `BmcVncProxyHandler`.

  ## ASRock (AMI MegaRAC) flow

  ASRock Rack BMCs use **dual authentication**:

    1. **Redfish session** ... POST JSON to `/redfish/v1/SessionService/Sessions`
       to get an `X-Auth-Token` header. Used for static asset proxying and
       WebSocket authentication.

    2. **Web API session** ... POST form-encoded to `/api/session` with plaintext
       `username` / `password`. Returns a `QSESSIONID` cookie and a
       `CSRFToken` in the JSON response body. Required for `/api/*` endpoints
       (e.g. `/api/kvm/token`).

  Both sessions are established during `create/1` and stored in the session
  map. The asset proxy controller uses whichever credentials are appropriate
  for the target URL.
  """

  require Logger

  @recv_timeout 15_000

  @type vendor :: :supermicro | :asrock

  @type session :: %{
          vendor: vendor(),
          host: String.t(),
          cookies: String.t(),
          auth_token: String.t() | nil,
          csrf_token: String.t() | nil,
          privilege: non_neg_integer(),
          ws_port: non_neg_integer(),
          ws_path: String.t(),
          entry_token: String.t() | nil
        }

  @type bare_metal :: %{
          ipmi_host: String.t() | nil,
          bmc_username: String.t() | nil,
          bmc_password: binary() | nil,
          bmc_vendor: String.t() | nil
        }

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @doc """
  Creates an authenticated KVM session on a BMC.

  Dispatches to the vendor-specific handler based on `bmc_vendor`. Returns
  `{:error, ...}` if the vendor is not set or not recognized.
  """
  @spec create(bare_metal()) :: {:ok, session()} | {:error, String.t()}
  def create(%{ipmi_host: host, bmc_vendor: "supermicro"} = bm)
      when is_binary(host) and host != "" do
    Logger.info("KVM session: Supermicro login for #{host}")
    supermicro_login(host, bm)
  end

  def create(%{ipmi_host: host, bmc_vendor: "asrock"} = bm)
      when is_binary(host) and host != "" do
    Logger.info("KVM session: ASRock login for #{host}")
    asrock_login(host, bm)
  end

  def create(%{bmc_vendor: vendor}) when vendor in [nil, ""] do
    {:error, "BMC vendor not set ... edit this host and select a vendor"}
  end

  def create(%{bmc_vendor: vendor}) do
    {:error, "Unknown BMC vendor: #{vendor}"}
  end

  def create(_), do: {:error, "Missing ipmi_host"}

  # ---------------------------------------------------------------------------
  # Supermicro
  # ---------------------------------------------------------------------------

  @spec supermicro_login(String.t(), bare_metal()) :: {:ok, session()} | {:error, String.t()}
  defp supermicro_login(host, %{bmc_username: user, bmc_password: pass})
       when is_binary(user) and is_binary(pass) and user != "" do
    url = "https://#{host}/cgi/login.cgi"
    body = "name=#{URI.encode_www_form(user)}&pwd=#{URI.encode_www_form(pass)}"

    Logger.debug("KVM session: POST #{url}")

    with {:ok, _status, headers, _body} <- http_post(url, body, ~c"application/x-www-form-urlencoded"),
         {:ok, sid} <- extract_sid_cookie(headers) do
      Logger.debug("KVM session: got SID cookie, fetching bootstrap page")
      cookies = "SID=#{sid}"

      # Fetch the bootstrap page to get the entry_value token
      entry_token =
        case fetch_bootstrap_token(host, cookies) do
          {:ok, token} ->
            Logger.debug("KVM session: got entry_value token")
            token

          {:error, reason} ->
            Logger.warning("KVM session: bootstrap token failed (#{reason}), proceeding without")
            nil
        end

      {:ok,
       %{
         vendor: :supermicro,
         host: host,
         cookies: cookies,
         auth_token: nil,
         csrf_token: nil,
         privilege: 0,
         ws_port: 443,
         ws_path: "/",
         entry_token: entry_token
       }}
    else
      {:error, reason} ->
        Logger.error("KVM session: Supermicro login failed for #{host}: #{reason}")
        {:error, reason}
    end
  end

  defp supermicro_login(host, _) do
    {:error, "Missing BMC credentials for #{host}"}
  end

  @spec extract_sid_cookie(list()) :: {:ok, String.t()} | {:error, String.t()}
  defp extract_sid_cookie(headers) do
    cookies = find_all_cookies(headers)
    Logger.debug("KVM session: Set-Cookie headers: #{inspect(cookies)}")

    sid =
      Enum.find_value(cookies, fn cookie_str ->
        cookie_str
        |> String.split(";")
        |> Enum.find_value(fn part ->
          trimmed = String.trim(part)

          cond do
            String.starts_with?(trimmed, "SID=") and trimmed != "SID=" ->
              String.trim_leading(trimmed, "SID=")

            true ->
              nil
          end
        end)
      end)

    case sid do
      nil -> {:error, "No SID in Set-Cookie headers: #{inspect(cookies)}"}
      val -> {:ok, val}
    end
  end

  @spec fetch_bootstrap_token(String.t(), String.t()) ::
          {:ok, String.t()} | {:error, String.t()}
  defp fetch_bootstrap_token(host, cookies) do
    url = "https://#{host}/cgi/url_redirect.cgi?url_name=man_ikvm_html5_bootstrap"
    Logger.debug("KVM session: GET #{url}")

    with {:ok, _status, _headers, body} <- http_get(url, cookies) do
      case Regex.run(~r/id="entry_value"\s+value="([^"]+)"/, body, capture: :all_but_first) do
        [token] -> {:ok, token}
        _ -> {:error, "entry_value not found in bootstrap HTML"}
      end
    end
  end

  # ---------------------------------------------------------------------------
  # ASRock (AMI MegaRAC) ... dual auth (Redfish + web session)
  # ---------------------------------------------------------------------------

  @spec asrock_login(String.t(), bare_metal()) :: {:ok, session()} | {:error, String.t()}
  defp asrock_login(host, %{bmc_username: user, bmc_password: pass})
       when is_binary(user) and is_binary(pass) and user != "" do
    with {:ok, auth_token} <- asrock_redfish_login(host, user, pass),
         :ok <- asrock_cleanup_kvm_sessions(host, auth_token),
         :ok <- asrock_flush_web_session(host, user, pass),
         {:ok, qsession_id, csrf_token, privilege} <- asrock_web_login(host, user, pass) do
      # Fetch the KVM token from /api/settings/media/h5viewercfg ... this is the
      # same endpoint the viewer JS calls during init.  We pre-fetch it so we
      # can inject window.session_info before the viewer loads, guaranteeing it
      # has a valid token even if the XHR proxy hasn't responded yet.
      kvm_session_info =
        case asrock_kvm_session_info(host, qsession_id, csrf_token) do
          {:ok, info} -> info
          {:error, reason} ->
            Logger.warning("KVM session: h5viewercfg fetch failed (#{reason}), viewer will retry via proxy")
            nil
        end

      Logger.info("KVM session: ASRock auth complete for #{host} (token=#{kvm_session_info && Map.get(kvm_session_info, "token", "nil") |> String.slice(0, 8)}...)")

      {:ok,
       %{
         vendor: :asrock,
         host: host,
         cookies: "QSESSIONID=#{qsession_id}",
         auth_token: auth_token,
         csrf_token: csrf_token,
         privilege: privilege,
         ws_port: 443,
         ws_path: "/kvm",
         entry_token: kvm_session_info && Map.get(kvm_session_info, "token"),
         kvm_session_info: kvm_session_info
       }}
    end
  end

  defp asrock_login(host, _) do
    {:error, "Missing BMC credentials for #{host}"}
  end

  @spec asrock_redfish_login(String.t(), String.t(), String.t()) ::
          {:ok, String.t()} | {:error, String.t()}
  defp asrock_redfish_login(host, user, pass) do
    url = "https://#{host}/redfish/v1/SessionService/Sessions"
    payload = Jason.encode!(%{"UserName" => user, "Password" => pass})

    Logger.debug("KVM session: Redfish POST #{url}")

    case http_post(url, payload, ~c"application/json") do
      {:ok, status, headers, _body} when status in [200, 201] ->
        case find_header(headers, "x-auth-token") do
          {:ok, token} ->
            token_str = to_string_safe(token)
            # Extract Location header to identify our session path (used to
            # avoid deleting our own session during cleanup)
            session_path =
              case find_header(headers, "location") do
                {:ok, loc} -> to_string_safe(loc)
                :error -> nil
              end

            Logger.debug("KVM session: got X-Auth-Token for ASRock (session=#{session_path})")
            # Store our session path in process dictionary for cleanup step
            Process.put(:asrock_own_session_path, session_path)
            {:ok, token_str}

          :error ->
            {:error, "Redfish session created but no X-Auth-Token header"}
        end

      {:ok, status, _headers, body} ->
        {:error, "Redfish session HTTP #{status}: #{String.slice(body, 0, 200)}"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec asrock_web_login(String.t(), String.t(), String.t()) ::
          {:ok, String.t(), String.t(), non_neg_integer()} | {:error, String.t()}
  defp asrock_web_login(host, user, pass) do
    url = "https://#{host}/api/session"
    body = "username=#{URI.encode_www_form(user)}&password=#{URI.encode_www_form(pass)}"

    Logger.debug("KVM session: Web API POST #{url}")

    # ASRock BMCs enforce Origin-based CSRF protection on /api/session.
    # Without a matching Origin header the endpoint returns HTTP 400.
    extra_headers = [{~c"Origin", String.to_charlist("https://#{host}")}]

    case http_post(url, body, ~c"application/x-www-form-urlencoded", extra_headers) do
      {:ok, status, headers, resp_body} when status in [200, 201] ->
        cookies = find_all_cookies(headers)

        qsid =
          Enum.find_value(cookies, fn cookie_str ->
            cookie_str
            |> String.split(";")
            |> Enum.find_value(fn part ->
              trimmed = String.trim(part)

              if String.starts_with?(trimmed, "QSESSIONID=") and trimmed != "QSESSIONID=" do
                String.trim_leading(trimmed, "QSESSIONID=")
              end
            end)
          end)

        {csrf, privilege} =
          case Jason.decode(resp_body) do
            {:ok, %{"CSRFToken" => token} = data} ->
              {token, Map.get(data, "privilege", 4)}

            _ ->
              {nil, 4}
          end

        case {qsid, csrf} do
          {nil, _} ->
            {:error, "Web login succeeded but no QSESSIONID cookie (headers: #{inspect(cookies)})"}

          {_, nil} ->
            {:error, "Web login succeeded but no CSRFToken in response body"}

          {q, c} ->
            Logger.debug("KVM session: got QSESSIONID + CSRFToken for ASRock (privilege=#{privilege})")
            {:ok, q, c, privilege}
        end

      {:ok, status, _headers, body} ->
        {:error, "Web API session HTTP #{status}: #{String.slice(body, 0, 200)}"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Create and immediately destroy a temporary web session to flush any stale
  # KVM session the BMC is holding for this user.
  #
  # When a user's web session (QSESSIONID) has an active KVM WebSocket session,
  # the BMC refuses new KVM connections with CMD_CONNECTION_FAILED(59).
  # Logging in and immediately logging out forces the BMC to release the slot.
  @spec asrock_flush_web_session(String.t(), String.t(), String.t()) :: :ok
  defp asrock_flush_web_session(host, user, pass) do
    Logger.debug("KVM session: flushing stale web session for #{host}")

    url = "https://#{host}/api/session"
    body = "username=#{URI.encode_www_form(user)}&password=#{URI.encode_www_form(pass)}"
    extra_headers = [{~c"Origin", String.to_charlist("https://#{host}")}]

    case http_post(url, body, ~c"application/x-www-form-urlencoded", extra_headers) do
      {:ok, status, headers, resp_body} when status in [200, 201] ->
        cookies = find_all_cookies(headers)

        qsid =
          Enum.find_value(cookies, fn cookie_str ->
            cookie_str
            |> String.split(";")
            |> Enum.find_value(fn part ->
              trimmed = String.trim(part)

              if String.starts_with?(trimmed, "QSESSIONID=") and trimmed != "QSESSIONID=" do
                String.trim_leading(trimmed, "QSESSIONID=")
              end
            end)
          end)

        csrf =
          case Jason.decode(resp_body) do
            {:ok, %{"CSRFToken" => token}} -> token
            _ -> nil
          end

        # Immediately delete this temporary session ... this should also
        # terminate any KVM WebSocket session the BMC was holding.
        if qsid do
          delete_headers = [
            {~c"Cookie", String.to_charlist("QSESSIONID=#{qsid}")},
            {~c"X-CSRFTOKEN", String.to_charlist(csrf || "")},
            {~c"Origin", String.to_charlist("https://#{host}")},
            {~c"User-Agent", ~c"Mozilla/5.0"}
          ]

          case :httpc.request(
                 :delete,
                 {String.to_charlist(url), delete_headers},
                 http_opts(),
                 []
               ) do
            {:ok, {{_, del_status, _}, _, _}} ->
              Logger.debug("KVM session: flushed web session → HTTP #{del_status}")

            {:error, reason} ->
              Logger.warning("KVM session: flush DELETE failed: #{inspect(reason)}")
          end

          # Give the BMC a moment to release the KVM slot
          Process.sleep(500)
        end

      {:ok, status, _, _} ->
        Logger.warning("KVM session: flush web login HTTP #{status}, skipping")

      {:error, reason} ->
        Logger.warning("KVM session: flush web login failed: #{inspect(reason)}, skipping")
    end

    :ok
  end

  # Kill all existing Redfish sessions on the BMC before creating our own.
  #
  # ASRock BMCs have a limited number of KVM session slots (typically 2-4).
  # Stale sessions from previous connections (e.g. closed browser tabs) linger
  # until they time out. If slots are full the BMC rejects new connections
  # with CMD_MAX_SESSION_CLOSE(22).
  #
  # We list all Redfish sessions and delete every one except our own (the one
  # we just created in `asrock_redfish_login/3`).
  @spec asrock_cleanup_kvm_sessions(String.t(), String.t()) :: :ok
  defp asrock_cleanup_kvm_sessions(host, auth_token) do
    url = "https://#{host}/redfish/v1/SessionService/Sessions"
    Logger.debug("KVM session: listing Redfish sessions for cleanup")

    headers = [
      {~c"X-Auth-Token", String.to_charlist(auth_token)},
      {~c"User-Agent", ~c"Mozilla/5.0"}
    ]

    case :httpc.request(:get, {String.to_charlist(url), headers}, http_opts(), []) do
      {:ok, {{_, status, _}, _resp_headers, resp_body}} when status in 200..299 ->
        body_str = to_string_safe(resp_body)

        case Jason.decode(body_str) do
          {:ok, %{"Members" => members}} when is_list(members) ->
            Logger.debug("KVM session: found #{length(members)} Redfish sessions")
            delete_other_sessions(host, auth_token, members)

          _ ->
            Logger.warning("KVM session: unexpected session list format, skipping cleanup")
        end

      {:ok, {{_, status, _}, _, _}} ->
        Logger.warning("KVM session: session list HTTP #{status}, skipping cleanup")

      {:error, reason} ->
        Logger.warning("KVM session: session list failed (#{inspect(reason)}), skipping cleanup")
    end

    :ok
  end

  @spec delete_other_sessions(String.t(), String.t(), list()) :: :ok
  defp delete_other_sessions(host, auth_token, members) do
    headers = [
      {~c"X-Auth-Token", String.to_charlist(auth_token)},
      {~c"User-Agent", ~c"Mozilla/5.0"}
    ]

    # Delete every session except our own so KVM slots are freed.
    own_path = Process.get(:asrock_own_session_path)

    Enum.each(members, fn
      %{"@odata.id" => path} when is_binary(path) ->
        if path == own_path or String.ends_with?(to_string(own_path || ""), path) do
          Logger.debug("KVM session: keeping own session #{path}")
        else
          url = "https://#{host}#{path}"
          Logger.debug("KVM session: deleting Redfish session #{path}")

          case :httpc.request(:delete, {String.to_charlist(url), headers}, http_opts(), []) do
            {:ok, {{_, del_status, _}, _, _}} ->
              Logger.debug("KVM session: DELETE #{path} → #{del_status}")

            {:error, reason} ->
              Logger.warning("KVM session: DELETE #{path} failed: #{inspect(reason)}")
          end
        end

      _ ->
        :ok
    end)

    :ok
  end

  # Fetch KVM session info from the BMC's h5viewercfg endpoint.
  #
  # The ASRock viewer calls GET /api/settings/media/h5viewercfg during init.
  # The response includes a one-time KVM `token` that the viewer sends in its
  # first WebSocket message (454-byte binary auth payload).  Without a valid
  # token the BMC closes the KVM WebSocket after ~3 seconds.
  #
  # We pre-fetch this so we can inject `window.session_info` before the viewer
  # JS loads, ensuring the token is available immediately.
  @spec asrock_kvm_session_info(String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, String.t()}
  defp asrock_kvm_session_info(host, qsession_id, csrf_token) do
    url = "https://#{host}/api/settings/media/h5viewercfg"
    Logger.debug("KVM session: GET #{url}")

    headers = [
      {~c"Cookie", String.to_charlist("QSESSIONID=#{qsession_id}")},
      {~c"X-CSRFTOKEN", String.to_charlist(csrf_token)},
      {~c"Origin", String.to_charlist("https://#{host}")},
      {~c"User-Agent", ~c"Mozilla/5.0"}
    ]

    case :httpc.request(
           :get,
           {String.to_charlist(url), headers},
           http_opts(),
           []
         ) do
      {:ok, {{_, status, _}, _resp_headers, resp_body}} when status in 200..299 ->
        body_str = to_string_safe(resp_body)
        Logger.debug("KVM session: h5viewercfg response: #{String.slice(body_str, 0, 200)}")

        case Jason.decode(body_str) do
          {:ok, %{"token" => token} = data} when is_binary(token) and token != "" ->
            Logger.debug("KVM session: got KVM session info (token=#{String.slice(token, 0, 8)}...)")
            {:ok, data}

          {:ok, decoded} ->
            Logger.warning("KVM session: h5viewercfg missing token: #{inspect(decoded)}")
            {:error, "h5viewercfg response missing 'token' key"}

          {:error, _} ->
            {:error, "h5viewercfg response not valid JSON: #{String.slice(body_str, 0, 200)}"}
        end

      {:ok, {{_, status, _}, _headers, resp_body}} ->
        {:error, "h5viewercfg HTTP #{status}: #{String.slice(to_string_safe(resp_body), 0, 200)}"}

      {:error, reason} ->
        {:error, "h5viewercfg request failed: #{inspect(reason)}"}
    end
  end

  # ---------------------------------------------------------------------------
  # HTTP helpers
  # ---------------------------------------------------------------------------

  @spec http_get(String.t(), String.t()) ::
          {:ok, non_neg_integer(), list(), String.t()} | {:error, String.t()}
  defp http_get(url, cookies) do
    url_cl = String.to_charlist(url)

    headers = [
      {~c"Cookie", String.to_charlist(cookies)},
      {~c"User-Agent", ~c"Mozilla/5.0"}
    ]

    case :httpc.request(:get, {url_cl, headers}, http_opts(), []) do
      {:ok, {{_, status, _}, resp_headers, resp_body}} when status in 200..299 ->
        {:ok, status, resp_headers, to_string_safe(resp_body)}

      {:ok, {{_, status, _}, _headers, resp_body}} ->
        {:error, "HTTP #{status}: #{String.slice(to_string_safe(resp_body), 0, 200)}"}

      {:error, reason} ->
        {:error, "HTTP request failed: #{inspect(reason)}"}
    end
  end

  @spec http_post(String.t(), String.t(), charlist(), list()) ::
          {:ok, non_neg_integer(), list(), String.t()} | {:error, String.t()}
  defp http_post(url, body, content_type, extra_headers \\ []) do
    url_cl = String.to_charlist(url)
    body_cl = String.to_charlist(body)

    headers = [{~c"User-Agent", ~c"Mozilla/5.0"}] ++ extra_headers

    case :httpc.request(
           :post,
           {url_cl, headers, content_type, body_cl},
           http_opts(),
           []
         ) do
      {:ok, {{_, status, _}, resp_headers, resp_body}} when status in 200..299 ->
        {:ok, status, resp_headers, to_string_safe(resp_body)}

      {:ok, {{_, status, _}, _headers, resp_body}} ->
        {:error, "HTTP #{status}: #{String.slice(to_string_safe(resp_body), 0, 200)}"}

      {:error, reason} ->
        {:error, "HTTP request failed: #{inspect(reason)}"}
    end
  end

  @spec http_opts() :: keyword()
  defp http_opts do
    [
      ssl: [{:verify, :verify_none}, {:versions, [:"tlsv1.2", :"tlsv1.3"]}],
      timeout: @recv_timeout,
      autoredirect: true
    ]
  end

  # Collect ALL Set-Cookie values from response headers
  @spec find_all_cookies(list()) :: [String.t()]
  defp find_all_cookies(headers) do
    Enum.reduce(headers, [], fn
      {name, value}, acc ->
        name_str =
          case name do
            n when is_list(n) -> List.to_string(n)
            n when is_binary(n) -> n
          end

        if String.downcase(name_str) == "set-cookie" do
          [to_string_safe(value) | acc]
        else
          acc
        end
    end)
    |> Enum.reverse()
  end

  # Find a single header value by name (case-insensitive)
  @spec find_header(list(), String.t()) :: {:ok, charlist() | binary()} | :error
  defp find_header(headers, target) do
    target_lower = String.downcase(target)

    Enum.find_value(headers, :error, fn
      {name, value} ->
        name_str =
          case name do
            n when is_list(n) -> List.to_string(n)
            n when is_binary(n) -> n
          end

        if String.downcase(name_str) == target_lower do
          {:ok, value}
        end
    end)
  end

  @spec to_string_safe(charlist() | binary()) :: String.t()
  defp to_string_safe(data) when is_list(data), do: List.to_string(data)
  defp to_string_safe(data) when is_binary(data), do: data
end
