# Known Limitations

This is a production-like deployment demonstration, not evidence that MKAP is
production-ready, independently audited, or suitable for unrestricted use.
Keep the following release and operational gates open.

## Package and source limitations

- The Laravel application uses Composer `path` repositories for local
  `core`, `server`, and `laravel-server` package source. The client uses
  `file:../../javascript`. These are pinned by the repository checkout and
  lockfiles but are **not published registry artifacts**.
- The protected-export and Redis limiter features used here must be released
  in compatible package versions before this demo can validate a clean
  deployment using only published packages. No release or tag is created by
  this work.
- The current client is Node.js. Flutter/Dart secure platform storage is not
  demonstrated by these containers; no browser SDK is used.

## Infrastructure and scenario limits

- The multi-instance overlay is limited to two Laravel instances on one Docker
  host. Database, Redis, named volumes, Nginx, and secret files are single-host.
- MySQL and Redis are single processes without replication, HA, failover, or
  multi-region recovery. Redis AOF is restart persistence, not a complete
  backup/restore or high-availability plan.
- App-to-MySQL/Redis and Caddy-to-Nginx traffic is plain TCP inside the Docker
  host's private networks. This is not a multi-host encrypted transport
  configuration.
- Caddy's internal CA and loopback port bindings are for local testing, not
  public TLS deployment. No DNS, public certificate, WAF, or live
  infrastructure is configured.
- Compose secret files are host-mounted files with local permissions. They
  are not encrypted by the Compose project and do not replace KMS/HSM-backed
  production secret delivery.
- The client shares a read-only protected-export volume with the app and
  separately mounts the wrapping key. This intentionally simplifies local
  integration; it is not an end-user export delivery channel.
- Runtime database access is DML-only, but the one-shot bootstrap role retains
  schema-scoped DDL permissions. Protect bootstrap access and do not expose it
  to the web application.
- Backups are documented, but automated encrypted backup/restore, key
  rotation/recovery, certificate rotation, and disaster-recovery rehearsals
  are not provided.

## What container tests do and do not establish

The deployed-container script verifies protocol requests, HTTPS, size limits,
expiration, proof rejection, replay/concurrent replay, shared Redis limiting,
restart persistence, backend outages, and log contents against this local
source build. Passing it establishes only those observed behaviors in the
tested Docker/Windows environment and pinned image set.

It does not establish:

- compatibility of currently published package versions with protected
  exports or Redis limiting;
- behavior across separate Docker hosts, database engines, database drivers,
  TLS-terminated public infrastructure, or production worker counts;
- external KMS controls, key custody/rotation, endpoint/device secure storage,
  production-grade backup/restore, or operational resilience;
- resistance to all attacks, independent cryptographic review, or formal
  production readiness.

Before any genuine production-readiness assessment, release and test compatible
packages, validate the target databases and external secret manager, implement
multi-host network/storage/failover, exercise recovery and key rotation, and
obtain an independent security review. Do not describe this demonstration as
an audit or production certification.
