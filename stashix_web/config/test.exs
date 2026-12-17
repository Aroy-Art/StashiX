# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :stashix, Stashix.Repo,
  username: "stashix",
  password: "stashix",
  hostname: "localhost",
  # CI sets DB_PORT to a per-run port (see .forgejo/workflows/test.yaml).
  port: String.to_integer(System.get_env("DB_PORT", "5432")),
  database: "stashix_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  # One connection per concurrent test case (max_cases in test_helper.exs), so
  # async tests don't queue for a checkout and time out on a busy machine.
  # Capped: on a many-core CI runner schedulers * 2 runs past Postgres'
  # max_connections ("too many clients already").
  pool_size: min(System.schedulers_online() * 2, 20)

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :stashix, StashixWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "iRGLHcGBd5gTKQwa2rkuYEQ0kmHPu2DrJPUzSeyDqqjqAARAPjmmHiLBfXK63zhy",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

config :stashix, Oban, testing: :manual

# Sandboxed tests must not share cached summary numbers
config :stashix, Stashix.Library.SummaryCache, ttl_ms: 0

# Tests run Stashix.Vault.Rekey themselves, inside the SQL sandbox.
config :stashix, :rekey_vault_on_start, false

# Metadata source HTTP calls are stubbed with Req.Test in tests
config :stashix, :metadata_req_options, plug: {Req.Test, Stashix.Metadata.HTTP}

# The Kobo store proxy is off unless a test turns it on (stubbed with Req.Test)
config :stashix, kobo_proxy: false, kobo_req_options: [plug: {Req.Test, Stashix.Kobo.Store}]

# Rendered pages go to a throwaway dir, not the repo's tmp/data
config :stashix, page_cache_dir: Path.join(System.tmp_dir!(), "stashix_test_pages")
config :stashix, calibre_cache_dir: Path.join(System.tmp_dir!(), "stashix_test_calibre")
config :stashix, calibre_poll_ms: nil

# Any free port, so a test run doesn't clash with the dev server or another run
config :stashix, metrics_port: 0
