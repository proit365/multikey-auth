# Deployment Security Checklist

The controls below describe the local Compose demonstration only. A passing
container test is not a security audit or production-readiness assessment.

| Control | Demonstrated configuration | Validation |
|---|---|---|
| HTTPS required | Node SDK default is HTTPS-only; Caddy redirects HTTP and issues a local test certificate | `scripts/validate.ps1` verifies SDK rejection, redirect, trusted HTTPS |
| Certificate verification | Node trusts only the public CA copied from Caddy's volume | Successful HTTPS request; no `rejectUnauthorized: false` |
| Secret separation | Laravel app key, MySQL roles, Redis password, MKAP master key, and export-wrapping key are separate mounted files | Secret generation and log/image scans |
| No secrets in image/build context | `.dockerignore` excludes local `.env`, `secrets/`, vendor, state, and logs; real keys are not Docker build arguments | Image-history scan in validation |
| Production configuration | `APP_ENV=production`, `APP_DEBUG=false`, logging to stderr, Redis limiter selected | Compose inspection and live request tests |
| Request-size limits | Caddy/Nginx 2 MiB; Laravel challenge 64 KiB; authenticated body 1 MiB | Deployed 413 tests |
| Challenge expiration | 30-second challenge lifetime | Deployed expiry test |
| Replay protection | Persistent conditional consume in the shared MySQL database | Replay after restart; duplicate proof race across two instances |
| Shared rate limit | Redis Lua `INCR`/`EXPIRE` decision with authenticated Redis | Cross-instance HTTP 429 and rate-counter persistence after Redis restart |
| Persistent state | MySQL, Redis AOF, and protected export use named volumes | App/DB/Redis restart checks |
| Database least privilege | Bootstrap role is schema-scoped; runtime role has only SELECT/INSERT/UPDATE/DELETE | Container UID and grant checks; authenticated flow |
| Non-root services | Database, Redis, PHP-FPM, Nginx, Caddy, and client use non-root UIDs | UID checks in validation script |
| Network exposure | Only Caddy maps ports, and both are bound to loopback; database/cache/app networks are internal | Compose config and port check |
| Log hygiene | Laravel logs to stderr; Nginx log format excludes query strings and headers | Generated credentials, client secrets, challenge responses, and proofs scanned |
| Backend failure | Database/Redis errors are surfaced; no in-memory fallback selected | Stop/recovery tests against containers |

## Operational controls not satisfied by this local demo

- Replace local Docker Compose file secrets with an orchestrator secret manager
  or external KMS/HSM. The local host directory is permission-restricted, but
  Docker Compose file secrets are not a production secret-management service.
- Replace Caddy's local internal CA with an organization-managed certificate
  lifecycle for any non-loopback environment.
- Enable authenticated TLS for network-separated MySQL and Redis if deployed
  across hosts; this example keeps backend traffic on one Docker host.
- Add HA/failover, monitoring/alerting, log retention/access policy, and
  incident-response procedures.
- Design and rehearse backups, restores, and independent key rotation/recovery
  in the target environment.
- Audit the key lifecycle, threat model, SDK secure storage, deployment, and
  protocol independently.

Never expose the demo's client secret pool, wrapping key, or service credentials
to a public network. The shared protected-export volume is a local testing
shortcut, not an export-distribution design recommendation.
