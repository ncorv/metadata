import Config

config :metadata,
  ecto_repos: [Metadata.Repo]

config :metadata, MetadataWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [formats: [json: MetadataWeb.ErrorJSON], layout: false],
  pubsub_server: Metadata.PubSub,
  live_view: [signing_salt: "metadata_lv_salt"],
  server: true

config :phoenix, :json_library, Jason

config :esbuild,
  version: "0.17.11",
  metadata: [
    args: ~w(js/app.js --bundle --target=es2017 --outdir=../priv/static/assets --external:/fonts/* --external:/images/* --jsx=automatic --loader:.js=jsx),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

import_config "#{config_env()}.exs"
