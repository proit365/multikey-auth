# MKAP Production Deployment Demonstration

This is a **local, production-like deployment exercise**, not a production
deployment, security audit, or claim that MKAP is suitable for unrestricted
production use. It is separate from the existing HTTP/SQLite development demo
in [`packages/docker-demo`](../../packages/docker-demo/).

## What this demonstrates

- Laravel 12 / PHP 8.3 with the MKAP Laravel server package.
- A separate Node.js client container using the maintained MKAP JavaScript SDK.
- Caddy HTTPS termination with a local internal CA, followed by Nginx and
  PHP-FPM on private Docker networks.
- MySQL challenge/key state and a read-only client export volume that persist
  across service restarts.
- Redis Lua-script rate limiting, Redis AOF persistence, mounted secret files,
  health checks, bounded request bodies, and non-root service users.
- A single-server configuration and a same-host, two-app-instance overlay.

The app and Node package use **local path dependencies from this repository**.
The deployment therefore exercises the current source checkout, not released
registry artifacts. Protected exports and the Redis limiter are not claimed to
be available in the currently published package versions. No package is
published or tagged by this demo.

## Requirements

- Docker Engine with Docker Compose v2.
- PowerShell 7 on Windows, or Bash plus OpenSSL on Linux/macOS.
- About 4 GB of free Docker storage for the pinned base images and build layers.
- Ports `8080` and `8443` free on the local machine.

## Single-server deployment

From the repository root, initialize ignored local secrets and the non-secret
Compose environment:

```powershell
Set-Location .\packages\production-demo
.\scripts\init-secrets.ps1
docker compose config -q
docker compose up --build -d
docker compose ps
```

On Linux/macOS, use `sh ./scripts/init-secrets.sh` in place of the PowerShell
script. Both scripts refuse to overwrite existing keys. The generated
`secrets/` directory and `.env` are ignored by Git. Keep a secure backup of the
generated keys; losing either MKAP key prevents decrypting existing server key
material or client exports.

The local proxy binds only to `127.0.0.1:8080` and `127.0.0.1:8443`. Caddy
generates a local certificate and CA, and the separate client container trusts
only the exported public CA certificate. For a host-side HTTPS health check:

```powershell
docker compose cp client:/caddy-ca/root.crt .\mkap-demo-root.crt
curl.exe --resolve mkap.local:8443:127.0.0.1 --cacert .\mkap-demo-root.crt `
  https://mkap.local:8443/up
```

Expected response: HTTP `200`. The root certificate is public but local to this
demo; do not install it as a general-purpose or production trust anchor.
Authenticated requests are exercised by the SDK client in the validation
suite, not by an unauthenticated `curl` call.

The Compose services are `proxy`, `nginx`, `app`, `database`, `redis`,
`bootstrap`, and the separate `client`. The one-shot `bootstrap` service waits
for healthy backends, runs migrations, and creates the demonstration client,
pool, and protected export. Only MySQL, Redis, and the export/CA data use
persistent volumes. The app does not expose a host port.

### Multi-instance deployment

The overlay scales only the Laravel/PHP-FPM service; the database, Redis,
protected-export volume, and reverse proxy remain shared on this one Docker
host:

```powershell
docker compose -f compose.yaml -f compose.multi.yaml up --build -d
docker compose ps app
```

The overlay configures two app replicas. Nginx uses Docker DNS service
discovery and round-robin FastCGI upstreams. The validation script checks that
both replicas serve authenticated calls, races duplicate proofs, replays a
consumed proof through the other replica, and verifies a shared Redis limit.
This is a **single-host** demonstration, not a multi-host or high-availability
deployment.

To return to one app instance, use:

```powershell
docker compose -f compose.yaml -f compose.multi.yaml down
docker compose up -d
```

### Automated deployed-container validation

Stop any manually running demo first because the suite binds the same
loopback ports. It creates a unique Compose project with fresh database,
Redis, and export volumes, runs the checks against those containers, then
removes only that test project and its volumes:

```powershell
.\scripts\validate.ps1
```

The suite requests image builds by default. `-SkipBuild` omits Compose's
`--build` flag, but Compose may still build images that are missing locally.
It checks:

1. A valid protected request returns HTTP `200`.
2. A tampered proof returns HTTP `401`.
3. An expired challenge returns HTTP `401`.
4. A replay returns HTTP `409`, including after app restart and through a
   different app replica. A 16-request identical-proof burst yields one `200`
   and fifteen `409` responses. This dispatches concurrent client requests,
   but does not instrument or guarantee overlap inside the server's critical
   section.
5. The SDK rejects plaintext HTTP, the proxy redirects it, and HTTPS succeeds
   with certificate verification enabled.
6. Challenge and authenticated request body limits return HTTP `413`.
7. Redis returns HTTP `429` at the configured challenge threshold across two
   app replicas, and the counter remains after a Redis restart.
8. Database and protected-export state survive app/database container restarts.
9. Database and Redis outages return HTTP `500` instead of silently falling
   back to volatile state; requests work again after recovery.
10. App, proxy, database, Redis, bootstrap, export-CA, and client logs contain
    none of the generated credentials, client secrets, challenge responses,
    or proofs observed by the test client.
11. Non-root identities (including named and group-qualified forms), actual
    service membership on the app/database/cache/edge networks, and the
    loopback-only host-port boundary are checked against the resolved Compose
    configuration and running containers.

Expected output consists of `PASS ...` lines for each check followed by
`PASS all deployed-container checks completed.` On failure the script stops
and tears down its uniquely named test project. Existing persistent volumes
for the default `mkap-production-demo` project are not removed.

Runtime validation was executed from this checkout on 2026-11-30. The
deployed-container suite passed, including successful authentication through
both app instances, cross-instance replay rejection, shared rate limiting,
restart persistence, backend outage/recovery, and secret/log checks. See the
[runtime validation report](../../packages/production-demo/RUNTIME-VALIDATION-REPORT.md)
for environment details, commands, results, and remaining limitations. This
local run is not evidence of production readiness; see
[known limitations](known-limitations.md).

### Environment reference

`packages/production-demo/.env.example` contains configuration values only;
secret values are kept in mounted files under the ignored `secrets/` directory.

| Variable | Demonstration value / purpose |
|---|---|
| `DB_DATABASE` | MySQL schema name (`mkap_demo`) |
| `DB_BOOTSTRAP_USERNAME` | Scoped schema/migration role (`mkap_bootstrap`) |
| `DB_RUNTIME_USERNAME` | Application DML-only role (`mkap_runtime`) |
| `MKAP_CHALLENGE_LIFETIME_SECONDS` | Challenge lifetime (30 seconds) |
| `MKAP_MAXIMUM_CHALLENGE_BODY_BYTES` | Challenge request cap (65,536 bytes) |
| `MKAP_MAXIMUM_AUTHENTICATED_BODY_BYTES` | Authenticated request cap (1 MiB) |
| `MKAP_CHALLENGE_RATE_LIMIT` | Shared challenge limit per client and window |
| `MKAP_AUTHENTICATE_RATE_LIMIT` | Shared authentication limit per client and window |
| `MKAP_RATE_LIMIT_DECAY_SECONDS` | Redis counter window (60 seconds) |
| `APP_KEY_FILE` | Mounted Laravel app-key file |
| `DB_PASSWORD_FILE` | Mounted bootstrap or runtime MySQL password |
| `REDIS_PASSWORD_FILE` | Mounted Redis password |
| `MKAP_MASTER_KEY_FILE` | Separate 32-byte master-key hex file |
| `MKAP_EXPORT_WRAPPING_KEY_FILE` | Separate 32-byte client-export wrapping-key hex file |

Other useful values are set directly by Compose: `APP_ENV=production`,
`APP_DEBUG=false`, `LOG_CHANNEL=stderr`, `LOG_LEVEL=warning`,
`MKAP_RATE_LIMITER_DRIVER=redis`, and `REDIS_CLIENT=predis`.

### Restart, upgrade, backup, and restore

- Restart one service without deleting its volumes:
  `docker compose restart app` (or `database`, `redis`, `proxy`).
- Rebuild after source/config changes:
  `docker compose up --build -d`; for two replicas, use the overlay command
  above.
- Before an upgrade, back up the MySQL schema/data, protected export volume,
  and secret files as one coordinated recovery set. Encrypt and access-control
  backups; the export wrapping key and master key must be stored separately
  from the backup.
- A MySQL dump can be created without putting its password in the command
  line:

  ```powershell
  New-Item -ItemType Directory -Force .\backups | Out-Null
  docker compose exec -T database sh -ec 'MYSQL_PWD="$(cat /run/secrets/mysql_root_password)" mysqldump --single-transaction -uroot "$MYSQL_DATABASE"' > .\backups\mkap.sql
  docker compose cp app:/var/lib/mkap-exports/client-export.protected.json .\backups\client-export.protected.json
  ```

- Restore only into a deliberately selected demo project. Copy the dump into
  the database container and import it with the mounted root secret:

  ```powershell
  docker compose cp .\backups\mkap.sql database:/tmp/mkap.sql
  docker compose exec -T database sh -ec 'MYSQL_PWD="$(cat /run/secrets/mysql_root_password)" mysql -uroot "$MYSQL_DATABASE" < /tmp/mkap.sql'
  ```

  Restore the protected export to the same persistent export volume and
  preserve its restrictive file mode and ownership. The Redis rate counter is
  short-lived; this local demo uses AOF and does not provide Redis failover or
  a separately tested Redis backup/restore procedure.

`docker compose down` retains named volumes. `docker compose down --volumes`
deletes database, Redis, export, and local CA state; use it only when you
intend to reset the demo.

### Troubleshooting

- Docker daemon unavailable: start Docker Desktop/Engine and verify
  `docker info`.
- Missing secret files: run the setup script; do not copy credentials into
  `.env`, source, build arguments, or command-line options.
- Ports busy: stop the conflicting local service; do not expose additional
  ports to work around the conflict.
- App unhealthy: inspect `docker compose logs bootstrap app database redis`.
- Client TLS error: wait for `export-ca` to complete and recreate the client
  after Caddy regenerates its CA; do not disable certificate validation.
- `403` or missing pool: inspect the one-shot `bootstrap` logs and verify that
  its MySQL user is the bootstrap role.
- Database restore/key mismatch: restore database, protected export, master
  key, and wrapping key from the same backup set.

## Explicit scope limits

This stack is intended for local validation only. It uses local-source MKAP
packages, a file-mounted demo secret store, a self-generated local CA, and
same-host Docker volumes. It does not provide an external KMS, public
certificate management, multi-host storage, database/Redis TLS, failover,
device secure storage, independent security review, or evidence of
production-readiness. See [known limitations](known-limitations.md) and the
[security checklist](security-checklist.md) before interpreting test results.
