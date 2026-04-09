defmodule MetadataWeb.BootFilesController do
  @moduledoc """
  Boot file endpoints: SSE stream, userdata YAML, apkovl tarball, modloop, kernel, and initrd.
  These are consumed by the ephemeral Alpine and cloud-init, not the API consumer.
  """
  use Phoenix.Controller, formats: [:json]
  use OpenApiSpex.ControllerSpecs

  alias Metadata.Configs
  alias Metadata.CloudInit

  tags ["boot-files"]

  operation :stream,
    summary: "SSE stream of live provisioning events",
    responses: [
      ok: {"Event stream", "text/event-stream", %OpenApiSpex.Schema{type: :string}}
    ]

  def stream(conn, _params) do
    MetadataWeb.Stream.call(conn)
  end

  operation :userdata,
    summary: "cloud-init user-data YAML for a MAC",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"cloud-init user-data", "application/yaml", %OpenApiSpex.Schema{type: :string}},
      bad_request: {"Missing MAC", "text/plain", %OpenApiSpex.Schema{type: :string}},
      not_found: {"No config for MAC", "text/plain", %OpenApiSpex.Schema{type: :string}}
    ]

  def userdata(conn, params) do
    with {:ok, mac} <- require_mac(params),
         {:ok, config} <- fetch_config_for_userdata(mac) do
      tftp_host = Application.get_env(:metadata, :tftp_host, "169.254.169.254")
      http_port = Application.get_env(:metadata, :port, 4000)
      metadata_url = "http://#{tftp_host}:#{http_port}"

      conn
      |> put_resp_content_type("application/yaml")
      |> send_resp(200, CloudInit.render(config, mac, metadata_url))
    else
      {:error, {:bad_request, msg}} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(400, msg)

      {:error, {:not_found, msg}} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(404, msg)
    end
  end

  operation :apkovl,
    summary: "Alpine apkovl overlay tarball (provisioning scripts + config)",
    responses: [
      ok: {"apkovl tarball", "application/gzip", %OpenApiSpex.Schema{type: :string, format: :binary}},
      not_found: {"File not found", "text/plain", %OpenApiSpex.Schema{type: :string}}
    ]

  def apkovl(conn, _params) do
    tftp_root = Application.get_env(:metadata, :tftp_root, "/opt/metadata/tftp")
    apkovl = Path.join(Path.dirname(tftp_root), "metadata.apkovl.tar.gz")

    if File.exists?(apkovl) do
      conn
      |> put_resp_content_type("application/gzip")
      |> send_file(200, apkovl)
    else
      send_resp(conn, 404, "apkovl not found")
    end
  end

  operation :modloop,
    summary: "Alpine modloop squashfs (kernel modules)",
    responses: [
      ok: {"modloop-lts binary", "application/octet-stream", %OpenApiSpex.Schema{type: :string, format: :binary}},
      not_found: {"File not found", "text/plain", %OpenApiSpex.Schema{type: :string}}
    ]

  def modloop(conn, _params) do
    tftp_root = Application.get_env(:metadata, :tftp_root, "/opt/metadata/tftp")
    modloop = Path.join(Path.dirname(tftp_root), "modloop-lts")

    if File.exists?(modloop) do
      conn
      |> put_resp_content_type("application/octet-stream")
      |> send_file(200, modloop)
    else
      send_resp(conn, 404, "modloop-lts not found")
    end
  end

  operation :kernel,
    summary: "Alpine kernel image (vmlinuz-lts) served over HTTP",
    responses: [
      ok: {"vmlinuz-lts binary", "application/octet-stream", %OpenApiSpex.Schema{type: :string, format: :binary}},
      not_found: {"File not found", "text/plain", %OpenApiSpex.Schema{type: :string}}
    ]

  def kernel(conn, _params) do
    tftp_root = Application.get_env(:metadata, :tftp_root, "/opt/metadata/tftp")
    kernel = Path.join(tftp_root, "vmlinuz-lts")

    if File.exists?(kernel) do
      conn
      |> put_resp_content_type("application/octet-stream")
      |> send_file(200, kernel)
    else
      send_resp(conn, 404, "vmlinuz-lts not found")
    end
  end

  operation :initrd,
    summary: "Alpine initrd / ramdisk (initramfs-lts) served over HTTP",
    responses: [
      ok: {"initramfs-lts binary", "application/octet-stream", %OpenApiSpex.Schema{type: :string, format: :binary}},
      not_found: {"File not found", "text/plain", %OpenApiSpex.Schema{type: :string}}
    ]

  def initrd(conn, _params) do
    tftp_root = Application.get_env(:metadata, :tftp_root, "/opt/metadata/tftp")
    initrd = Path.join(tftp_root, "initramfs-lts")

    if File.exists?(initrd) do
      conn
      |> put_resp_content_type("application/octet-stream")
      |> send_file(200, initrd)
    else
      send_resp(conn, 404, "initramfs-lts not found")
    end
  end

  # -- private helpers --

  defp require_mac(%{"mac" => mac}) when is_binary(mac) and mac != "", do: {:ok, mac}
  defp require_mac(_), do: {:error, {:bad_request, "mac query parameter is required"}}

  defp fetch_config_for_userdata(mac) do
    case Configs.get_config(mac) do
      nil -> {:error, {:not_found, "no config found for mac #{mac}"}}
      config -> {:ok, config}
    end
  end
end
