defmodule MetadataWeb.CloudInitController do
  use Phoenix.Controller, formats: [:json]

  require Logger

  alias Metadata.Configs

  @network_config String.trim("""
  version: 2
  ethernets:
    id0:
      match:
        name: "*"
      dhcp4: true
  """)

  def meta_data(conn, %{"mac" => mac}) do
    Logger.info("#{peer(conn)} - #{conn.request_path}")

    hostname =
      case Configs.get_config(mac) do
        %{hostname: h} when is_binary(h) and h != "" -> h
        _ -> "guest"
      end

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, "instance-id: #{mac}\nhostname: #{hostname}")
  end

  def vendor_data(conn, %{"mac" => _mac}) do
    Logger.info("#{peer(conn)} - #{conn.request_path}")

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, "")
  end

  def network_config(conn, %{"mac" => _mac}) do
    Logger.info("#{peer(conn)} - #{conn.request_path}")

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, @network_config)
  end

  defp peer(conn) do
    conn.remote_ip |> :inet.ntoa() |> to_string()
  end
end
