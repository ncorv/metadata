defmodule Metadata.BMC.RedfishCrawler do
  @moduledoc """
  Redfish hardware inventory crawler with live progress reporting.

  Starts at the bare metal's `redfish_endpoint` and recursively follows every
  `@odata.id` link it finds, building a flat inventory of hardware components.

  Progress is reported in real time by sending tagged messages to `progress_pid`
  (when provided). The message shapes are:

      {:crawl_progress, :queued,   %{url: url, parent: parent_url | nil, depth: depth}}
      {:crawl_progress, :scanning, %{url: url, depth: depth, parent: parent_url | nil}}
      {:crawl_progress, :done,     %{url: url, component: atom() | nil, links_found: non_neg_integer()}}
      {:crawl_progress, :error,    %{url: url, reason: String.t()}}

  Each discovered resource is classified by its `@odata.type` string and
  upserted into `hardware_components`. The crawl is depth-first, bounded by
  `@max_depth` and a visited-set to prevent cycles. Only same-origin URLs are
  followed.

  TLS certificate verification is disabled (`verify_none`) because most BMC
  firmwares ship with self-signed certificates.
  """

  alias Metadata.HardwareComponents

  @type bare_metal :: %{
          redfish_endpoint: String.t() | nil,
          bmc_username: String.t() | nil,
          bmc_password: binary() | nil
        }

  @max_depth 6
  @max_urls 500
  @request_timeout 10_000

  # Redfish keys whose values are bidirectional cross-references, not navigation
  # properties. Following them creates graph cycles (e.g. Systems/1 → Chassis/1
  # → Systems/1 → ...). We skip them entirely during link extraction.
  @skip_link_keys ~w(Links RelatedItem Actions Oem @Redfish.ActionInfo)

  # Map fragments of @odata.type strings to component_type atoms.
  @type_map %{
    "Processor" => :cpu,
    "Memory" => :memory,
    "Drive" => :hard_disk,
    "Storage" => :hard_disk,
    "PowerSupply" => :power_supply,
    "Power" => :power_supply,
    "PCIeDevice" => :pci_device,
    "PCIeFunction" => :pci_device,
    "EthernetInterface" => :network_device,
    "NetworkAdapter" => :network_device,
    "NetworkInterface" => :network_device
  }

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @spec crawl(bare_metal(), String.t(), pid() | nil) ::
          {:ok, non_neg_integer()} | {:error, String.t()}
  def crawl(bare_metal, mac, progress_pid \\ nil)

  def crawl(%{redfish_endpoint: ep}, _mac, _progress_pid) when ep in [nil, ""],
    do: {:error, "No Redfish endpoint configured"}

  def crawl(bare_metal, mac, progress_pid) do
    start_url = bare_metal.redfish_endpoint
    uri = URI.parse(start_url)
    # Normalise: strip the default port so that URLs with and without ":443"
    # compare equal in the visited set (some BMCs emit absolute @odata.id
    # values that include the default port; others omit it).
    base_url = build_base_url(uri)

    HardwareComponents.delete_for_mac(mac)

    notify(progress_pid, :queued, %{url: start_url, parent: nil, depth: 0})

    {count, _visited} =
      crawl_url(bare_metal, mac, base_url, start_url, MapSet.new(), 0, nil, progress_pid)

    {:ok, count}
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  # Returns {count, updated_visited} so the visited set can be threaded through
  # sibling branches in the reduce below. Without this, sibling B would not know
  # about URLs already explored by sibling A and would re-crawl them.
  defp crawl_url(_bare_metal, _mac, _base_url, _url, visited, depth, _parent, _progress_pid)
       when depth > @max_depth,
       do: {0, visited}

  defp crawl_url(_bare_metal, _mac, _base_url, _url, visited, _depth, _parent, _progress_pid)
       when map_size(visited) >= @max_urls,
       do: {0, visited}

  defp crawl_url(bare_metal, mac, base_url, url, visited, depth, parent_url, progress_pid) do
    if MapSet.member?(visited, url) do
      {0, visited}
    else
      visited = MapSet.put(visited, url)

      notify(progress_pid, :scanning, %{url: url, depth: depth, parent: parent_url})

      case fetch(bare_metal, url) do
        {:ok, body} ->
          {stored_count, component_type} = maybe_store_component(body, mac)
          child_urls = extract_odata_ids(body, base_url)

          # Announce undiscovered children as queued before recursing into them.
          # Use current visited set so we don't announce URLs already explored by
          # ancestors (e.g. the self-referencing @odata.id of the current page).
          Enum.each(child_urls, fn child_url ->
            unless MapSet.member?(visited, child_url) do
              notify(progress_pid, :queued, %{url: child_url, parent: url, depth: depth + 1})
            end
          end)

          notify(progress_pid, :done, %{
            url: url,
            component: component_type,
            links_found: length(child_urls)
          })

          # Thread the visited set through siblings so each sibling sees URLs
          # already explored by the previous siblings and does not re-visit them.
          {total_count, final_visited} =
            Enum.reduce(child_urls, {stored_count, visited}, fn child_url, {acc_count, acc_visited} ->
              {child_count, new_visited} =
                crawl_url(bare_metal, mac, base_url, child_url, acc_visited, depth + 1, url, progress_pid)

              {acc_count + child_count, new_visited}
            end)

          {total_count, final_visited}

        {:error, reason} ->
          notify(progress_pid, :error, %{url: url, reason: reason})
          {0, visited}
      end
    end
  end

  defp notify(nil, _status, _meta), do: :ok
  defp notify(pid, status, meta), do: send(pid, {:crawl_progress, status, meta})

  defp fetch(bare_metal, url) do
    auth = build_auth(bare_metal)
    char_url = to_charlist(url)
    headers = [{~c"Accept", ~c"application/json"} | auth]

    case :httpc.request(
           :get,
           {char_url, headers},
           [{:ssl, [{:verify, :verify_none}]}, {:timeout, @request_timeout}],
           []
         ) do
      {:ok, {{_version, 200, _reason}, _headers, body}} ->
        parse_body(body)

      {:ok, {{_version, _status, _reason}, _headers, _body}} ->
        {:error, "Non-200 response"}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  end

  defp build_auth(%{bmc_username: user, bmc_password: pass})
       when is_binary(user) and user != "" and is_binary(pass) and pass != "" do
    credentials = Base.encode64("#{user}:#{to_string(pass)}")
    auth_header = to_charlist("Basic #{credentials}")
    [{~c"Authorization", auth_header}]
  end

  defp build_auth(_bare_metal), do: []

  defp parse_body(body) when is_list(body), do: parse_body(to_string(body))

  defp parse_body(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, map} -> {:ok, map}
      {:error, _} -> {:error, "Invalid JSON response"}
    end
  end

  defp extract_odata_ids(body, base_url) when is_map(body) do
    body
    |> collect_odata_ids([])
    |> Enum.map(&resolve_url(&1, base_url))
    |> Enum.map(&normalize_url/1)
    |> Enum.filter(&String.starts_with?(&1, base_url))
    |> Enum.uniq()
  end

  # Collects @odata.id values from navigation properties only.
  # Skips @skip_link_keys (Links, RelatedItem, Actions, Oem, etc.) which
  # contain bidirectional cross-references ... following those creates graph
  # cycles that cause the crawler to loop indefinitely.
  defp collect_odata_ids(map, acc) when is_map(map) do
    id_acc =
      case Map.get(map, "@odata.id") do
        nil -> acc
        id when is_binary(id) -> [id | acc]
        _ -> acc
      end

    Enum.reduce(map, id_acc, fn
      {"@odata.id", _}, inner_acc ->
        inner_acc

      {key, _}, inner_acc when key in @skip_link_keys ->
        # Skip cross-reference keys ... they cause bidirectional cycles
        inner_acc

      {_k, v}, inner_acc when is_map(v) ->
        collect_odata_ids(v, inner_acc)

      {_k, v}, inner_acc when is_list(v) ->
        Enum.reduce(v, inner_acc, &collect_odata_ids_from_value/2)

      _, inner_acc ->
        inner_acc
    end)
  end

  defp collect_odata_ids(_, acc), do: acc

  defp collect_odata_ids_from_value(item, acc) when is_map(item), do: collect_odata_ids(item, acc)
  defp collect_odata_ids_from_value(_, acc), do: acc

  defp resolve_url(path, base_url) do
    if String.starts_with?(path, "http"), do: path, else: base_url <> path
  end

  # Strip the default port so URLs with and without ":443" compare equal.
  defp normalize_url(url) do
    case URI.parse(url) do
      %URI{scheme: "https", port: 443} = uri -> URI.to_string(%{uri | port: nil})
      %URI{scheme: "http", port: 80} = uri -> URI.to_string(%{uri | port: nil})
      _ -> url
    end
  end

  defp build_base_url(%URI{scheme: scheme, host: host, port: port}) do
    default = if scheme == "https", do: 443, else: 80

    if is_nil(port) or port == default do
      "#{scheme}://#{host}"
    else
      "#{scheme}://#{host}:#{port}"
    end
  end

  # Returns {stored_count, component_type | nil}
  defp maybe_store_component(body, mac) when is_map(body) do
    odata_type = Map.get(body, "@odata.type", "")
    odata_id = Map.get(body, "@odata.id")

    case classify_type(odata_type) do
      nil ->
        {0, nil}

      component_type ->
        attrs = %{
          bare_metal_mac: mac,
          component_type: component_type,
          name: Map.get(body, "Name") || Map.get(body, "Id"),
          manufacturer: Map.get(body, "Manufacturer"),
          model: Map.get(body, "Model"),
          serial_number: Map.get(body, "SerialNumber"),
          odata_id: odata_id,
          odata_type: odata_type,
          raw_data: body
        }

        case HardwareComponents.upsert_component(attrs) do
          {:ok, _} -> {1, component_type}
          {:error, _} -> {0, nil}
        end
    end
  end

  defp maybe_store_component(_, _), do: {0, nil}

  defp classify_type(odata_type) when is_binary(odata_type) do
    Enum.find_value(@type_map, fn {fragment, atom} ->
      if String.contains?(odata_type, fragment), do: atom
    end)
  end

  defp classify_type(_), do: nil
end
