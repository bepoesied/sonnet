# Sonnet

Sonnet is a Phoenix-based web application.

## Community

Join our Matrix space: [#sonnetaudiobookserver:matrix.org](https://matrix.to/#/#sonnetaudiobookserver:matrix.org)

## Deployment

The application is containerized and hosted at `quay.io/drangon/sonnet`.

> [!IMPORTANT]
> For security, the application must be served over HTTPS and should be deployed
> behind a reverse proxy like Traefik or Nginx.

### Environment Variables

The following environment variables must be configured in your production
environment.

#### Phoenix & Endpoint

- `PHX_HOST`: The public domain name of your application (e.g.,
  `sonnet.example.com`).
- `PORT`: The internal port the application listens on (default: `4000`).
- `SECRET_KEY_BASE`: A secret key used to sign and encrypt cookies. You can
  generate one using:

  ```bash
  openssl rand -base64 64 | paste --delimiters '' --serial
  ```

- `DNS_CLUSTER_QUERY`: (Optional) Used for service discovery in clustered
  environments.

#### Database

- `DATABASE_URL`: The Ecto connection string (e.g.,
  `ecto://user:pass@host/database`).
- `POOL_SIZE`: (Optional) The database pool size (default: `10`).
- `ECTO_IPV6`: (Optional) Set to `true` if your database requires IPv6.

#### OIDC Authentication

- `SONNET_OIDC_ISSUER`: The OIDC issuer URL (e.g.,
  `https://auth.example.com/application/o/sonnet/` or
  `https://keycloak.example.com/realms/main`).
- `SONNET_OIDC_CLIENT_ID`: Your confidential OIDC client ID (shared by web and
  mobile).
- `SONNET_OIDC_CLIENT_SECRET`: Your confidential OIDC client secret.
- `SONNET_MOBILE_REDIRECT_URIS`: (Optional) Comma-separated list of exact
  allowlisted mobile callback URIs (default: `sonnet://auth/callback`).
- `SONNET_ADMIN_GROUPS`: (Optional) Comma-separated list of exact OIDC group
  names granted admin permissions (e.g., `sonnet-admins`). When set, Sonnet
  requests the `groups` OIDC scope, syncs the `groups` claim on login, and
  restricts uploading, editing, and deleting books as well as accessing `/oban`
  to users in at least one listed group. When unset or empty, all authenticated
  users have access.

Sonnet uses a single confidential OIDC client for both web and mobile login.
Register `https://<PHX_HOST>/auth/callback` as the redirect URI in your identity
provider — mobile apps authenticate through Sonnet's backend handoff
(`GET /auth/mobile/authorize` → `POST /api/auth/mobile/exchange`), so you do not
need a second OIDC client or custom URL schemes registered in your IdP.

Legacy `SONNET_OIDCC_ISSUER`, `SONNET_OIDCC_CLIENT_ID`, and
`SONNET_OIDCC_CLIENT_SECRET` environment variable names are still accepted as
fallbacks.

#### S3 Storage

- `SONNET_S3_ACCESS_KEY_ID`: Your S3 access key.
- `SONNET_S3_ACCESS_KEY_SECRET`: Your S3 secret key.
- `SONNET_S3_BUCKET`: The name of the S3 bucket.
- `SONNET_S3_HOST`: The S3 endpoint host (e.g., `s3.amazonaws.com`).
- `SONNET_S3_REGION`: (Optional) The S3 region (default: `us-east-1`).
- `SONNET_S3_SCHEME`: (Optional) The S3 scheme, e.g., `https://` (default:
  `https://`).
- `SONNET_S3_PORT`: (Optional) The S3 port (default: `443`).
- `SONNET_S3_PREFIX`: (Optional) A prefix for stored objects.

#### Metadata Lookup

- `SONNET_AUDIOBOOKDB_API_KEY`: (Optional) API key for
  [AudiobookDB](https://audiobookdb.org) used by the admin Match Metadata page.

### Running the Application

You can pull and run the image from [quay.io](https://quay.io/drangon/sonnet).

#### 1. Run Migrations

Before starting the server, run the database migrations:

```bash
docker run --rm \
  -e DATABASE_URL=... \
  quay.io/drangon/sonnet /app/bin/migrate
```

#### 2. Start the Server

```bash
docker run -p 4000:4000 \
  -e PHX_HOST=sonnet.example.com \
  -e DATABASE_URL=... \
  -e SECRET_KEY_BASE=... \
  -e SONNET_OIDC_ISSUER=... \
  -e SONNET_OIDC_CLIENT_ID=... \
  -e SONNET_OIDC_CLIENT_SECRET=... \
  -e SONNET_S3_ACCESS_KEY_ID=... \
  -e SONNET_S3_ACCESS_KEY_SECRET=... \
  -e SONNET_S3_BUCKET=... \
  -e SONNET_S3_HOST=... \
  quay.io/drangon/sonnet
```

### Health Check

The application provides a health check endpoint at `/health` which returns a
simple `ok` response. This can be used for container health checks or load
balancer probes.

```bash
curl http://localhost:4000/health
```

## Development

This project uses [devenv](https://devenv.sh/) to manage local development
dependencies and tools.

1. Run `devenv up --mode all` to start the required background services
   (PostgreSQL, etc.).
1. In a new terminal, run `mix setup` to install dependencies and setup the
   database.
1. Start the Phoenix server with `mix phx.server` or inside IEx with `iex -S mix
phx.server`.

Now you can visit [`localhost:4001`](https://localhost:4001) from your browser.

There are 2 debug consoles available:

1. The Phoenix LiveDashboard
   [`localhost:4001/dev/dashboard`](https://localhost:4001/dev/dashboard)
1. The Oban Dashboard
   [`localhost:4001/dev/oban`](https://localhost:4001/dev/oban)

To login to the app use `user` `user`. To configure keylcoak use `admin` `admin`
if the default config does not meet your needs.

To enable AudiobookDB metadata lookup locally, store an API key in SecretSpec:
`secretspec set SONNET_AUDIOBOOKDB_API_KEY --profile development`.
