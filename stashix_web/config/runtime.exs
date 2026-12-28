# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/stashix start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") || System.get_env("MIX_ENV") == "prod" do
  config :stashix, StashixWeb.Endpoint, server: true
end

jwt_secret =
  case {System.get_env("JWT_SECRET"), config_env()} do
    {secret, _env} when is_binary(secret) and secret != "" ->
      secret

    {_, :prod} ->
      raise """
      environment variable JWT_SECRET is missing.
      You can generate one by calling: mix phx.gen.secret
      """

    _ ->
      "dev-secret-change-in-production"
  end

config :stashix, Stashix.Auth.Guardian, secret_key: jwt_secret

# Installs that ran without STASHIX_ENCRYPTION_KEY encrypted with this key.
# Kept so their stored secrets stay readable after setting an explicit key.
derived_vault_key = :crypto.hash(:sha256, "stashix-vault:" <> jwt_secret)

vault_key =
  case {System.get_env("STASHIX_ENCRYPTION_KEY"), config_env()} do
    {key, _env} when is_binary(key) and key != "" ->
      case Base.decode64(String.trim(key)) do
        {:ok, <<_::binary-size(32)>> = decoded} ->
          decoded

        {:ok, decoded} ->
          raise """
          environment variable STASHIX_ENCRYPTION_KEY must decode to 32 bytes, \
          got #{byte_size(decoded)}.
          You can generate one by calling: openssl rand -base64 32
          """

        :error ->
          raise """
          environment variable STASHIX_ENCRYPTION_KEY is not valid base64.
          You can generate one by calling: openssl rand -base64 32
          """
      end

    {_, :prod} ->
      raise """
      environment variable STASHIX_ENCRYPTION_KEY is missing.
      You can generate one by calling: openssl rand -base64 32
      """

    _ ->
      derived_vault_key
  end

config :stashix, Stashix.Vault,
  ciphers: [
    default: {Cloak.Ciphers.AES.GCM, tag: "AES.GCM.V2", key: vault_key, iv_length: 12},
    retired:
      {Stashix.Vault.LegacyCipher, tag: "AES.GCM.V1", keys: Enum.uniq([vault_key, derived_vault_key]), iv_length: 12}
  ]

# Storage paths. Read here rather than in config.exs so releases pick them up
# at boot instead of baking in whatever was set at build time. When DATA_DIR
# is set, the storage dirs default to subdirectories of it; the specific env
# vars still take precedence.
env_path = fn var ->
  case System.get_env(var) do
    value when is_binary(value) and value != "" -> value
    _ -> nil
  end
end

data_dir = env_path.("DATA_DIR")
under_data_dir = fn sub -> data_dir && Path.join(data_dir, sub) end

path_overrides =
  [
    data_dir: data_dir,
    thumbnail_dir: env_path.("THUMBNAIL_DIR") || under_data_dir.("thumbnails"),
    image_cache_dir: env_path.("IMAGE_CACHE_DIR") || under_data_dir.("cache/images/resized"),
    page_cache_dir: env_path.("PAGE_CACHE_DIR") || under_data_dir.("cache/pages"),
    calibre_cache_dir: env_path.("CALIBRE_CACHE_DIR") || under_data_dir.("cache/calibre"),
    metadata_image_dir: env_path.("METADATA_IMAGE_DIR") || under_data_dir.("cache/images/metadata")
  ]
  |> Enum.reject(fn {_key, value} -> is_nil(value) end)

if path_overrides != [] do
  config :stashix, path_overrides
end

# Source link (Settings → About, User-Agent) and the User-Agent itself. AGPL
# section 13: forks running modified code point STASHIX_SOURCE_URL at their own.
if source_url = env_path.("STASHIX_SOURCE_URL") do
  config :stashix, source_url: source_url
end

if user_agent = env_path.("STASHIX_USER_AGENT") do
  config :stashix, user_agent: user_agent
end

# Kobo sync passes the device's other store calls on to Kobo (Stashix.Kobo.Store).
if System.get_env("KOBO_PROXY") in ~w(false 0 no off) do
  config :stashix, kobo_proxy: false
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :stashix, Stashix.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"
  port = String.to_integer(System.get_env("PORT") || "4000")

  config :stashix, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :stashix, StashixWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port,
      # Streamed ZIP downloads block on the client, and a browser can pause
      # reading (save dialog, slow disk) far longer than the 30s default.
      thousand_island_options: [transport_options: [send_timeout: 300_000]]
    ],
    # PHX_HOST plus loopback, so opening the server on this machine works
    # without setting PHX_HOST. "//host" matches any scheme and port.
    check_origin: ["//#{host}", "//localhost", "//127.0.0.1", "//[::1]"],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :stashix, StashixWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :stashix, StashixWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
