# Known Limitations

## Blocking the requested deployment demonstration

1. **No production Compose stack or application image:** the existing Compose
   file is the loopback HTTP development demo and intentionally uses SQLite.
   It does not contain Laravel, a TLS proxy, MySQL/PostgreSQL, shared Redis, or
   a protected-export client.
2. **Protected-export changes are local source only:** PHP, Node, and Dart
   source implementations pass the current local interoperability tests, but
   no corresponding package release has been verified from Packagist, npm, or
   pub.dev. Do not assume released SDKs can load the new envelope.
3. **No external key-management implementation:** server master keys and export
   wrapping keys require application-supplied providers. Interfaces alone do
   not demonstrate KMS integration, access policy, rotation, or recovery.
4. **No deployed-container validation:** the Docker CLI is installed, but the
   Docker Engine is unavailable in the current environment. Clean builds,
   service health checks, actual HTTPS, backend outages, restart persistence,
   and log scans therefore remain unrun.

## Multi-instance support

The source components needed for a shared topology exist: PDO challenge state
is persistent, challenge consumption is conditional and database-backed, and
the optional Redis limiter uses one Lua script for increment-and-check
atomicity. This is not sufficient to claim multi-instance support. No
cross-worker replay race, Redis rate-limit, supported database-driver, or
load-balancer integration test has been completed. Keep deployment scope
limited to **unverified single-instance** until those tests pass; do not enable
multiple server instances based solely on these source features.

## Other open production-readiness gates

- MySQL/PostgreSQL behavior, binary columns, timestamps, and locking semantics
  have not been validated as part of this deployment task.
- Shared Redis availability, authentication, TLS, persistence, eviction, and
  failure behavior have not been exercised in a deployed application.
- Request-size restrictions at the reverse proxy and PHP runtime have not been
  integrated with Laravel's application-level limits.
- No production logging review, security-event retention policy, or automated
  secret scan of deployed logs has been performed.
- No backup/restore or key rotation/recovery runbook has been exercised.
- No independent security audit or production-readiness assessment has been
  performed.
- Flutter's protected-export loader is implemented, but secure platform
  storage adapters and device-level key storage are not demonstrated here.

Passing local unit/interoperability tests is not proof of production readiness,
independent audit, or suitability for unrestricted production use.
