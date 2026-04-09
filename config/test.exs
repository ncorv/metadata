import Config

config :metadata, Metadata.Repo,
  username: System.get_env("DB_USER", "postgres"),
  password: System.get_env("DB_PASSWORD", "postgres"),
  hostname: System.get_env("DB_HOST", "localhost"),
  port: String.to_integer(System.get_env("DB_PORT", "5432")),
  database: "metadata_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10

config :metadata, MetadataWeb.Endpoint,
  http: [port: 4002],
  secret_key_base: "test_only_secret_key_base_that_is_at_least_64_bytes_long_for_phoenix_sessions_etc",
  server: false

config :logger, level: :warning
