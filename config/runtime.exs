import Config

# pxe / tftp, set TFTP_HOST to enable
config :metadata,
  pxe_interface: System.get_env("PXE_INTERFACE", "0.0.0.0"),
  tftp_host:     System.get_env("TFTP_HOST"),
  tftp_root:     System.get_env("TFTP_ROOT")

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  config :metadata, Metadata.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "10"))

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one with: openssl rand -base64 48
      """

  port = String.to_integer(System.get_env("PORT", "4000"))

  host = System.get_env("PHX_HOST", "localhost")

  # check_origin: set to false for internal/bare-metal tooling where the
  # dashboard may be accessed via IP, hostname, or port-forward.
  # For internet-facing deploys, set CHECK_ORIGIN=strict and PHX_HOST to
  # the real hostname.
  check_origin =
    case System.get_env("CHECK_ORIGIN") do
      "strict" ->
        ["http://#{host}", "http://#{host}:#{port}", "https://#{host}"]
      _ ->
        false
    end

  config :metadata, MetadataWeb.Endpoint,
    url: [host: host, port: port],
    http: [port: port],
    secret_key_base: secret_key_base,
    check_origin: check_origin
end
