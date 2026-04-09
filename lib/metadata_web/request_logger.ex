defmodule MetadataWeb.RequestLogger do
  @moduledoc """
  Plug that records every HTTP request/response to a history ring buffer.

  Captures method, path, query params, status code, response time,
  and client IP. Sits in the plug pipeline before :match so it wraps
  the entire request lifecycle.

  Query from IEx:

      Metadata.History.recent(Metadata.HTTP.History)
      Metadata.History.find(Metadata.HTTP.History, & &1.status >= 400)
      Metadata.History.find(Metadata.HTTP.History, & &1.path =~ "/boot/")

  """

  alias Metadata.Net

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    start = System.monotonic_time(:microsecond)

    Plug.Conn.register_before_send(conn, fn conn ->
      elapsed_us = System.monotonic_time(:microsecond) - start

      entry = %{
        method:     conn.method,
        path:       conn.request_path,
        query:      conn.query_string,
        status:     conn.status,
        client_ip:  conn.remote_ip |> :inet.ntoa() |> to_string(),
        elapsed_us: elapsed_us,
        content_type: Plug.Conn.get_resp_header(conn, "content-type") |> List.first(),
        resp_bytes: resp_body_size(conn.resp_body)
      }

      Metadata.History.record(Metadata.HTTP.History, entry)
      broadcast_http_event(entry)
      conn
    end)
  end

  defp resp_body_size(nil), do: 0
  defp resp_body_size(body) when is_binary(body), do: byte_size(body)
  defp resp_body_size(body), do: IO.iodata_length(body)

  defp broadcast_http_event(entry) do
    mac = Net.extract_mac(entry.query, entry.path)

    if mac do
      payload = %{
        subsystem: :http,
        event: "#{entry.method} #{entry.path}",
        query: entry.query,
        status: entry.status,
        elapsed_us: entry.elapsed_us,
        resp_bytes: entry.resp_bytes,
        client_ip: entry.client_ip,
        timestamp: DateTime.utc_now()
      }

      Phoenix.PubSub.broadcast(Metadata.PubSub, "provision:#{mac}", {:provision_event, payload})
    end
  end
end
