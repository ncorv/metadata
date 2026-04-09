defmodule Mix.Tasks.Metadata.FetchIpxe do
  use Mix.Task

  @shortdoc "Download iPXE binaries into priv/tftp/"

  @moduledoc "downloads ipxe binaries from boot.ipxe.org into priv/tftp/"

  @binaries [
    {"undionly.kpxe",          "https://boot.ipxe.org/undionly.kpxe"},
    {"ipxe.efi",               "https://boot.ipxe.org/ipxe.efi"},
    {"arm64-efi/snponly.efi",  "https://boot.ipxe.org/arm64-efi/snponly.efi"}
  ]

  @impl Mix.Task
  def run(_args) do
    tftp_dir = Path.join([File.cwd!(), "priv", "tftp"])
    File.mkdir_p!(tftp_dir)
    File.mkdir_p!(Path.join(tftp_dir, "arm64-efi"))

    {:ok, _} = Application.ensure_all_started(:inets)
    {:ok, _} = Application.ensure_all_started(:ssl)

    Mix.shell().info("Downloading iPXE binaries to #{tftp_dir}/")
    Mix.shell().info("")

    Enum.each(@binaries, fn {filename, url} ->
      dest = Path.join(tftp_dir, filename)

      if File.exists?(dest) do
        size = File.stat!(dest).size
        Mix.shell().info("  ✓ #{filename} (#{fmt_bytes(size)}, already present)")
      else
        Mix.shell().info("  ↓ #{filename}")
        Mix.shell().info("    #{url}")

        opts = [ssl: [{:verify, :verify_none}], timeout: 30_000]
        req  = {String.to_charlist(url), []}

        case :httpc.request(:get, req, opts, body_format: :binary) do
          {:ok, {{_, 200, _}, _headers, body}} ->
            File.write!(dest, body)
            Mix.shell().info("    → #{fmt_bytes(byte_size(body))}")

          {:ok, {{_, code, reason}, _, _}} ->
            Mix.shell().error("    → HTTP #{code} #{reason}")

          {:error, reason} ->
            Mix.shell().error("    → error: #{inspect(reason)}")
        end
      end
    end)

    Mix.shell().info("")
    Mix.shell().info("Done. Set TFTP_HOST=<your-provisioning-network-ip> and start the app.")
    Mix.shell().info("The DHCP proxy will advertise that IP to PXE-booting machines.")
  end

  defp fmt_bytes(n) when n >= 1_048_576, do: "#{Float.round(n / 1_048_576, 1)} MB"
  defp fmt_bytes(n) when n >= 1_024,     do: "#{Float.round(n / 1_024, 1)} KB"
  defp fmt_bytes(n),                     do: "#{n} B"
end
