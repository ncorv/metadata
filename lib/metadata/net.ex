defmodule Metadata.Net do
  @moduledoc """
  Shared network utilities for MAC and IP handling.

  Provides canonical normalization and formatting used across DHCP, TFTP,
  HTTP, Provision, and Stream modules.

  ## MAC formats

      Metadata.Net.normalize_mac("52:54:00:39:2B:A8")  #=> "525400392ba8"
      Metadata.Net.normalize_mac("525400392ba8")        #=> "525400392ba8"
      Metadata.Net.format_mac("525400392ba8")           #=> "52:54:00:39:2B:A8"

  ## IP formats

      Metadata.Net.parse_ip("10.0.0.1")                 #=> {10, 0, 0, 1}
      Metadata.Net.format_ip({10, 0, 0, 1})             #=> "10.0.0.1"

  ## Binary MAC (from DHCP packets)

      Metadata.Net.encode_mac(<<0x52, 0x54, 0x00, 0x39, 0x2B, 0xA8>>)
      #=> "52:54:00:39:2B:A8"

  """

  @type ip4() :: {0..255, 0..255, 0..255, 0..255}

  # -- MAC --

  @doc "Strips a MAC to lowercase bare hex: `\"525400392ba8\"`."
  @spec normalize_mac(String.t()) :: String.t()
  def normalize_mac(mac) when is_binary(mac) do
    mac |> String.downcase() |> String.replace(~r/[^0-9a-f]/, "")
  end

  @doc "Formats bare hex MAC to colon-separated uppercase: `\"52:54:00:39:2B:A8\"`."
  @spec format_mac(String.t()) :: String.t()
  def format_mac(normalized) when byte_size(normalized) == 12 do
    normalized
    |> String.graphemes()
    |> Enum.chunk_every(2)
    |> Enum.map_join(":", &Enum.join/1)
    |> String.upcase()
  end

  def format_mac(other) when is_binary(other), do: String.upcase(other)

  @doc "Encodes a 6-byte binary MAC address to colon-separated uppercase string."
  @spec encode_mac(<<_::48>>) :: String.t()
  def encode_mac(mac) when is_binary(mac) and byte_size(mac) == 6 do
    mac
    |> :binary.bin_to_list()
    |> Enum.map_join(":", &(Integer.to_string(&1, 16) |> String.pad_leading(2, "0")))
  end

  @doc """
  Extracts a bare-hex MAC from a query string or URL path.

  Returns the normalized MAC or nil.
  """
  @spec extract_mac(String.t() | nil, String.t() | nil) :: String.t() | nil
  def extract_mac(query, path) do
    cond do
      is_binary(query) and String.contains?(query, "mac=") ->
        case Regex.run(~r/mac=([0-9a-fA-F:.\-]+)/, query) do
          [_, mac] -> normalize_mac(mac)
          _ -> nil
        end

      is_binary(path) ->
        case Regex.run(~r"/configs/([0-9a-fA-F:.\-]+)/", path) do
          [_, mac] -> normalize_mac(mac)
          _ -> nil
        end

      true ->
        nil
    end
  end

  # -- IP --

  @doc "Parses a dotted-quad string to a 4-tuple."
  @spec parse_ip(String.t()) :: ip4()
  def parse_ip("0.0.0.0"), do: {0, 0, 0, 0}

  def parse_ip(s) when is_binary(s) do
    [a, b, c, d] = String.split(s, ".") |> Enum.map(&String.to_integer/1)
    {a, b, c, d}
  end

  @doc "Formats a 4-tuple IP to a dotted-quad string."
  @spec format_ip(ip4()) :: String.t()
  def format_ip(ip) when is_tuple(ip) do
    ip |> Tuple.to_list() |> Enum.join(".")
  end

  # -- Events --

  @doc """
  Formats a raw event timeline (list of `{event, monotonic_ms}` tuples)
  into relative offsets from `started_at`.

  Returns `[{event, offset_ms}, ...]` in chronological order.
  """
  @spec format_events([{atom(), integer()}], integer()) :: [{atom(), integer()}]
  def format_events(events, started_at) when is_list(events) do
    events
    |> Enum.reverse()
    |> Enum.map(fn {event, ts} -> {event, ts - started_at} end)
  end

  # -- Formatting --

  @doc "Human-readable byte size: `\"1.2MB\"`, `\"847.0KB\"`, `\"512B\"`."
  @spec format_bytes(number()) :: String.t()
  def format_bytes(bytes) when is_number(bytes) and bytes >= 1_048_576 do
    "#{Float.round(bytes / 1_048_576, 1)}MB"
  end

  def format_bytes(bytes) when is_number(bytes) and bytes >= 1024 do
    "#{Float.round(bytes / 1024, 1)}KB"
  end

  def format_bytes(bytes) when is_number(bytes), do: "#{bytes}B"

  @doc "Human-readable transfer rate: `\"1.2MB/s\"`, `\"706.0KB/s\"`."
  @spec format_rate(number()) :: String.t()
  def format_rate(bps) when is_number(bps) and bps >= 1_048_576 do
    "#{Float.round(bps / 1_048_576, 1)}MB/s"
  end

  def format_rate(bps) when is_number(bps) and bps >= 1024 do
    "#{Float.round(bps / 1024, 1)}KB/s"
  end

  def format_rate(bps) when is_number(bps), do: "#{Float.round(bps * 1.0, 1)}B/s"
end
