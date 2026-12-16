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
#     PHX_SERVER=true bin/sonnet start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :sonnet, SonnetWeb.Endpoint, server: true
end

if config_env() != :test do
  case System.get_env("SONNET_AUDIOBOOKDB_API_KEY", "") |> String.trim() do
    "" -> :ok
    api_key -> config :sonnet, Sonnet.Metadata, api_key: api_key
  end
end

if config_env() == :prod do
  oidc_env! = fn primary, legacy ->
    System.get_env(primary) || System.get_env(legacy) ||
      raise "environment variable #{primary} is missing."
  end

  mobile_redirect_uris =
    case System.get_env("SONNET_MOBILE_REDIRECT_URIS") do
      nil ->
        ["sonnet://auth/callback"]

      raw ->
        raw
        |> String.split(",", trim: true)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
    end

  admin_groups =
    case System.get_env("SONNET_ADMIN_GROUPS") do
      nil ->
        []

      raw ->
        raw
        |> String.split(",", trim: true)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq()
    end

  config :sonnet, admin_groups: admin_groups

  config :sonnet, SonnetWeb.AuthController,
    client_id: oidc_env!.("SONNET_OIDC_CLIENT_ID", "SONNET_OIDCC_CLIENT_ID"),
    client_secret: oidc_env!.("SONNET_OIDC_CLIENT_SECRET", "SONNET_OIDCC_CLIENT_SECRET"),
    mobile_redirect_uris: mobile_redirect_uris

  config :sonnet, Sonnet.OIDC, issuer: oidc_env!.("SONNET_OIDC_ISSUER", "SONNET_OIDCC_ISSUER")

  config :ex_aws,
    access_key_id: System.fetch_env!("SONNET_S3_ACCESS_KEY_ID"),
    secret_access_key: System.fetch_env!("SONNET_S3_ACCESS_KEY_SECRET")

  config :sonnet,
    ingest_bucket: System.fetch_env!("SONNET_S3_BUCKET"),
    ingest_prefix: System.get_env("SONNET_S3_PREFIX", "")

  ingest_concurrency =
    case System.get_env("SONNET_INGEST_CONCURRENCY") do
      nil -> 3
      value -> max(String.to_integer(value), 1)
    end

  config :sonnet, Oban, queues: [default: 10, ingestion: ingest_concurrency]

  s3_scheme = System.get_env("SONNET_S3_SCHEME", "https://")

  config :ex_aws, :s3,
    host: System.fetch_env!("SONNET_S3_HOST"),
    scheme: s3_scheme,
    region: System.get_env("SONNET_S3_REGION", "us-east-1"),
    port: String.to_integer(System.get_env("SONNET_S3_PORT", "443"))

  if s3_scheme == "https://" do
    config :ex_aws,
      req_opts: [
        connect_options: [
          transport_opts: [middlebox_comp_mode: false]
        ]
      ]
  end

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :sonnet, Sonnet.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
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

  config :sonnet, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :sonnet, SonnetWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :sonnet, SonnetWeb.Endpoint,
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
  #     config :sonnet, SonnetWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
