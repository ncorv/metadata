defmodule Metadata.BMC.Redfish do
  @moduledoc """
  Redfish BMC operator.

  Sends power-management and boot-override commands to a physical host's
  baseboard management controller (BMC) via the Redfish RESTful API.

  `endpoint` must be the full Redfish system URL, e.g.:

      https://192.168.1.100/redfish/v1/Systems/1

  All HTTP calls use Basic authentication with the bare metal's
  `bmc_username` / `bmc_password`. TLS peer verification is intentionally
  disabled to accommodate the self-signed certificates that BMCs ship with.

  Redfish is preferred over IPMI when both are configured; the LiveView
  `BareMetalLive.Show` delegates to this module first.
  """

  require Logger

  @recv_timeout 15_000

  @type bare_metal :: %{
          redfish_endpoint: String.t() | nil,
          bmc_username: String.t() | nil,
          bmc_password: binary() | nil
        }

  @type power_state :: String.t()
  @type reset_type :: String.t()

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @doc """
  Returns the current power state as reported by the Redfish Systems resource.

  Returns `{:ok, "On"}`, `{:ok, "Off"}`, `{:ok, "Unknown"}`, or `{:error, reason}`.
  """
  @spec get_power_state(bare_metal()) :: {:ok, power_state()} | {:error, String.t()}
  def get_power_state(%{redfish_endpoint: ep}) when ep in [nil, ""],
    do: {:error, "No Redfish endpoint configured"}

  def get_power_state(bare_metal) do
    case request(:get, bare_metal, bare_metal.redfish_endpoint) do
      {:ok, %{"PowerState" => state}} -> {:ok, state}
      {:ok, _body} -> {:ok, "Unknown"}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Sends a Redfish `ComputerSystem.Reset` action to the BMC.

  `reset_type` must be one of: `"On"`, `"ForceOff"`, `"GracefulRestart"`,
  `"ForceRestart"`.
  """
  @spec power_action(bare_metal(), reset_type()) :: :ok | {:error, String.t()}
  def power_action(%{redfish_endpoint: ep}, _action) when ep in [nil, ""],
    do: {:error, "No Redfish endpoint configured"}

  def power_action(bare_metal, action)
      when action in ["On", "ForceOff", "GracefulRestart", "ForceRestart"] do
    url = reset_action_url(bare_metal.redfish_endpoint)

    with {:ok, _} <- request(:post, bare_metal, url, %{"ResetType" => action}) do
      :ok
    end
  end

  def power_action(_bare_metal, action), do: {:error, "Unknown Redfish reset type: #{action}"}

  @doc """
  Patches the Redfish Systems resource to set a one-time PXE boot override.

  The host will network-boot on its next power cycle only; subsequent boots
  revert to the configured boot order.
  """
  @spec set_pxe_boot_once(bare_metal()) :: :ok | {:error, String.t()}
  def set_pxe_boot_once(%{redfish_endpoint: ep}) when ep in [nil, ""],
    do: {:error, "No Redfish endpoint configured"}

  def set_pxe_boot_once(bare_metal) do
    payload = %{
      "Boot" => %{
        "BootSourceOverrideEnabled" => "Once",
        "BootSourceOverrideTarget" => "Pxe"
      }
    }

    with {:ok, _} <- request(:patch, bare_metal, bare_metal.redfish_endpoint, payload) do
      :ok
    end
  end

  # ---------------------------------------------------------------------------
  # Private HTTP helpers
  # ---------------------------------------------------------------------------

  # Unified HTTP request helper ... dispatches :get, :post, :patch.
  # Body map is JSON-encoded; nil body is used for GET.
  @spec request(atom(), bare_metal(), String.t(), map() | nil) ::
          {:ok, map()} | {:error, String.t()}
  defp request(method, bare_metal, url, body \\ nil) do
    url_cl = String.to_charlist(url)
    headers = auth_headers(bare_metal) ++ [{~c"Content-Type", ~c"application/json"}]

    httpc_request =
      case body do
        nil ->
          {url_cl, headers}

        _ ->
          json = Jason.encode!(body)
          {url_cl, headers, ~c"application/json", String.to_charlist(json)}
      end

    httpc_method = if body == nil, do: :get, else: method

    case :httpc.request(httpc_method, httpc_request, [ssl: ssl_opts(), timeout: @recv_timeout], []) do
      {:ok, {{_, status, _}, _resp_headers, resp_body}} when status in 200..299 ->
        parse_body(resp_body)

      {:ok, {{_, 204, _}, _resp_headers, _resp_body}} ->
        {:ok, %{}}

      {:ok, {{_, status, _}, _resp_headers, resp_body}} ->
        {:error, "HTTP #{status}: #{resp_body}"}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  end

  defp auth_headers(%{bmc_username: user, bmc_password: pass})
       when is_binary(user) and is_binary(pass) and user != "" do
    credentials = Base.encode64("#{user}:#{pass}")
    [{~c"Authorization", String.to_charlist("Basic #{credentials}")}]
  end

  defp auth_headers(_), do: []

  defp ssl_opts do
    [{:verify, :verify_none}, {:versions, [:"tlsv1.2", :"tlsv1.3"]}]
  end

  defp reset_action_url(endpoint) do
    endpoint
    |> String.trim_trailing("/")
    |> Kernel.<>("/Actions/ComputerSystem.Reset")
  end

  defp parse_body(body) when is_list(body), do: parse_body(List.to_string(body))

  defp parse_body(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, map} -> {:ok, map}
      {:error, _} -> {:error, "Invalid JSON in BMC response: #{String.slice(body, 0, 120)}"}
    end
  end
end
