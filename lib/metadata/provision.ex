defmodule Metadata.Provision do
  @moduledoc """
  Collates a full provisioning lifecycle by MAC address.

  Queries all three history buffers (DHCP, TFTP, HTTP), correlates
  records that belong to the same machine, and assembles a unified
  timeline sorted chronologically.

  From IEx:

      Metadata.Provision.trace("52:54:00:39:2B:A8")
      Metadata.Provision.trace("525400392ba8")          # bare MAC works too
      Metadata.Provision.list_macs()                     # all MACs seen

  """

  alias Metadata.History
  alias Metadata.Net

  @doc """
  Returns a full provisioning timeline for the given MAC address.

  Searches DHCP history by client_mac, HTTP history by MAC in query
  string, and TFTP history by client IP (correlated via DHCP records
  for the same MAC).
  """
  @spec trace(String.t()) :: %{mac: String.t(), records: non_neg_integer(), timeline: [map()]}
  def trace(mac) do
    normalized = Net.normalize_mac(mac)
    formatted  = Net.format_mac(normalized)

    dhcp_records = dhcp_for_mac(formatted)
    http_records = http_for_mac(normalized)

    # correlate TFTP by client IP from DHCP records
    client_ips = dhcp_records |> Enum.map(& &1.raw[:client_ip]) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    tftp_records = tftp_for_ips(client_ips)

    timeline =
      (dhcp_records ++ http_records ++ tftp_records)
      |> Enum.sort_by(& &1.at, DateTime)

    %{
      mac:       formatted,
      records:   length(timeline),
      timeline:  timeline
    }
  end

  @doc """
  Flushes all history for a MAC across DHCP, TFTP, and HTTP buffers.
  Called when an instance resets to `created` for re-provisioning so
  the stream replay only shows the current cycle.
  """
  @spec clear_history(String.t()) :: :ok
  def clear_history(mac) do
    normalized = Net.normalize_mac(mac)
    formatted  = Net.format_mac(normalized)

    # find client IPs associated with this MAC (for TFTP correlation) before clearing DHCP
    client_ips =
      History.find(Metadata.DHCP.History, fn e -> e.client_mac == formatted end)
      |> Enum.map(&Map.get(&1, :client_ip))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    History.clear_for(Metadata.DHCP.History, fn e -> e.client_mac == formatted end)

    History.clear_for(Metadata.HTTP.History, fn e ->
      mac_in_query?(e, normalized)
    end)

    if client_ips != [] do
      History.clear_for(Metadata.TFTP.History, fn e -> e.client in client_ips end)
    end

    :ok
  end

  @doc """
  Returns all unique MAC addresses seen across DHCP and HTTP history.
  """
  @spec list_macs() :: [String.t()]
  def list_macs do
    dhcp_macs =
      History.all(Metadata.DHCP.History)
      |> Enum.map(& &1.client_mac)

    http_macs =
      History.all(Metadata.HTTP.History)
      |> Enum.flat_map(&extract_mac_from_query/1)

    (dhcp_macs ++ http_macs)
    |> Enum.map(&Net.format_mac(Net.normalize_mac(&1)))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # -- DHCP records --

  defp dhcp_for_mac(formatted_mac) do
    History.find(Metadata.DHCP.History, fn entry ->
      entry.client_mac == formatted_mac
    end)
    |> Enum.map(fn entry ->
      %{
        at:        entry.recorded_at,
        subsystem: :dhcp,
        event:     entry.final_state,
        detail:    "arch=#{entry.client_arch} file=#{entry.boot_file}",
        elapsed:   "#{entry.elapsed_ms}ms",
        raw:       Map.drop(entry, [:recorded_at])
      }
    end)
  end

  # -- HTTP records --

  defp http_for_mac(normalized_mac) do
    History.find(Metadata.HTTP.History, fn entry ->
      mac_in_query?(entry, normalized_mac)
    end)
    |> Enum.map(fn entry ->
      path_with_query =
        if entry.query != "" do
          "#{entry.path}?#{entry.query}"
        else
          entry.path
        end

      %{
        at:        entry.recorded_at,
        subsystem: :http,
        event:     "#{entry.method} #{path_with_query}",
        detail:    "#{entry.status} #{entry.elapsed_us}µs #{entry.resp_bytes}B",
        elapsed:   "#{entry.elapsed_us}µs",
        raw:       Map.drop(entry, [:recorded_at])
      }
    end)
  end

  defp mac_in_query?(%{query: query, path: path}, normalized_mac) do
    String.contains?(query || "", "mac=#{normalized_mac}") or
      String.contains?(path, "/#{normalized_mac}/")
  end

  # -- TFTP records --

  defp tftp_for_ips([]), do: []

  defp tftp_for_ips(client_ips) do
    History.find(Metadata.TFTP.History, fn entry ->
      entry.client in client_ips
    end)
    |> Enum.map(fn entry ->
      rate = if entry.transfer_rate > 0, do: Net.format_rate(entry.transfer_rate), else: "n/a"

      %{
        at:        entry.recorded_at,
        subsystem: :tftp,
        event:     entry.filename,
        detail:    "#{entry.final_state} #{Net.format_bytes(entry.bytes_sent)} @ #{rate}",
        elapsed:   "#{entry.elapsed_ms}ms",
        raw:       Map.drop(entry, [:recorded_at])
      }
    end)
  end

  defp extract_mac_from_query(%{query: query}) when is_binary(query) do
    case Regex.run(~r/mac=([0-9a-fA-F:]+)/, query) do
      [_, mac] -> [mac]
      _ -> []
    end
  end

  defp extract_mac_from_query(_), do: []
end
