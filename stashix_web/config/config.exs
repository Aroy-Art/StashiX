# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

repo_tmp = Path.expand("../../tmp/data", __DIR__)

config :stashix,
  ecto_repos: [Stashix.Repo],
  generators: [timestamp_type: :utc_datetime],
  # Defaults only; env var overrides are applied in config/runtime.exs.
  data_dir: "/tmp/stashix",
  thumbnail_dir: Path.join(repo_tmp, "thumbnails"),
  image_cache_dir: Path.join(repo_tmp, "cache/images/resized"),
  page_cache_dir: Path.join(repo_tmp, "cache/pages"),
  metadata_image_dir: Path.join(repo_tmp, "cache/images/metadata"),
  # Shown on Settings → About and sent in the User-Agent. AGPL section 13:
  # point this at your own source if you run a modified version. Overridden at
  # runtime by STASHIX_SOURCE_URL (config/runtime.exs).
  source_url: "https://github.com/Aroy-Art/StashiX",
  # User-Agent for metadata sources and image hosts. nil builds it from the
  # version and source_url (Stashix.user_agent/0); STASHIX_USER_AGENT overrides.
  user_agent: nil

config :stashix, Oban,
  engine: Oban.Engines.Basic,
  repo: Stashix.Repo,
  queues: [metadata: 4, metadata_write: 2, health: 4],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    {Oban.Plugins.Lifeline, rescue_after: :timer.minutes(30)},
    {Oban.Plugins.Cron,
     crontab: [
       {"17 4 * * *", Stashix.Metadata.Workers.PruneCacheWorker},
       {"27 4 * * *", Stashix.Media.Workers.PruneRenderCacheWorker},
       {"37 4 * * *", Stashix.Shares.PruneWorker}
     ]}
  ]

config :stashix, :metadata_sources, [
  Stashix.Metadata.Sources.Metron,
  Stashix.Metadata.Sources.ComicVine,
  Stashix.Metadata.Sources.GCD
]

config :stashix, Stashix.Auth.Guardian,
  issuer: "stashix",
  secret_key: System.get_env("JWT_SECRET") || "dev-secret-change-in-production",
  ttl: {15, :minutes}

config :cors_plug,
  origin: ["*"],
  max_age: 86400,
  methods: ["GET", "POST", "PUT", "DELETE", "OPTIONS"]

# Configures the endpoint
config :stashix, StashixWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: StashixWeb.ErrorHTML, json: StashixWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Stashix.PubSub,
  live_view: [signing_salt: "l8B43e3a"]

# Interface languages. A locale is offered in Settings once it is listed here
# and has a priv/gettext/<locale> directory (`mix gettext.merge priv/gettext --locale <locale>`).
config :stashix, StashixWeb.Gettext,
  default_locale: "en",
  allowed_locales: ~w(en)

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.17.11",
  stashix: [
    args:
      ~w(js/app.js --bundle --splitting --format=esm --target=es2020 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.5",
  stashix: [
    args: ~w(
      --input=css/app.css
      --output=../priv/static/assets/app.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :console,
  format: "$time [$level] $message $metadata\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

config :mime, :types, %{
  "application/manifest+json" => ["webmanifest"]
}

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
