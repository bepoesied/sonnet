import Config

config :sonnet, Oban, testing: :manual

config :sonnet, SonnetWeb.AuthController,
  client_id: "sonnet-test",
  client_secret: "test-client-secret",
  mobile_redirect_uris: ["sonnet://auth/callback"]

config :sonnet, Sonnet.OIDC,
  start_worker: false,
  issuer: "https://issuer.example"

config :sonnet, :ingest_bucket, "sonnet-test"

config :sonnet, Sonnet.Metadata,
  api_key: "test-audiobookdb-key",
  req_opts: [
    plug: {Req.Test, Sonnet.Metadata},
    ssrf_check: [
      resolver: fn
        ~c"localhost", :inet, _timeout -> {:ok, [{127, 0, 0, 1}]}
        _host, :inet, _timeout -> {:ok, [{93, 184, 216, 34}]}
        _host, :inet6, _timeout -> {:error, :nxdomain}
      end
    ]
  ]

config :ex_aws,
  access_key_id: "test-access-key",
  secret_access_key: "test-secret-key",
  retries: [max_attempts: 1],
  req_opts: [plug: {Req.Test, Sonnet.Storage}]

config :ex_aws, :s3,
  host: "localhost",
  scheme: "http://",
  port: 3900,
  region: "us-east-1"

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :sonnet, Sonnet.Repo,
  username: "sonnet",
  password: "sonnet",
  hostname: "localhost",
  database: "sonnet_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :sonnet, SonnetWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "XGdsCRao0PeLReEbA5W9rf4KiAY3A9fBgYIsM55Q6BShu9+gl9QELpKEHBEactgr",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true
