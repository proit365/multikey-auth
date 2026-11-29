# MKAP Production Demo Runtime Validation

**Run date:** 2026-11-30  
**Scope:** Local Docker Compose deployment in `packages/production-demo`  
**Overall result:** **PASS** for the listed single-host runtime checks only. This is not a production-readiness or security certification.

## Environment

| Item | Observed |
|---|---|
| Host | Windows; Docker server ran Linux/amd64 containers |
| Docker Desktop | 4.99.0 |
| Docker Engine | 29.9.3 (API 1.56) |
| Docker Compose plugin | v5.7.0 |
| Node.js | Host syntax check: v26.13.1; deployed client image: v22.23.5 |
| Deployed service image versions | PHP-FPM 8.3.37, MySQL 8.4.13, Redis 7.4.12, Nginx 1.28.0, Caddy 2.11.9 |
| PowerShell | Windows PowerShell 5.1.26100.9818 available; PowerShell 7 (`pwsh`) was not installed |
| Docker storage at start | `docker system df`: 2.35 GB images, 3.826 GB build cache |
| Host free space at start | 59.85 GiB on C:, 8.29 GiB on the Q: repository volume |
| Host ports | 8080 and 8443 were available |
| Initial containers | None running; initial Git worktree was clean |

The demo documentation specifies PowerShell 7 on Windows. To avoid installing
software, the validation script was instead executed under the available
Windows PowerShell 5.1. It completed successfully, although PowerShell 5.1
rendered Docker's normal stderr progress messages as `NativeCommandError`
diagnostics. The script's final exit code was 0. PowerShell 7 behavior was not
tested.

The runtime suite used a new, uniquely named Compose project and fresh named
volumes; Docker's existing image/build cache was reused. The suite removed its
containers, networks, and volumes on exit. Existing `.env` and secret files
were not displayed, changed, or copied into the report. No images were
published and no commits or pushes were made.

## Remediation follow-up (2026-11-30)

The results below were executed after the validation-review remediations.
They supersede earlier results for the changed checks; the complete runtime
suite was rerun against deployed containers.

### Previously executed baseline

The earlier run identified validation gaps: root identities with non-root
groups could pass the old user check; cleanup failures could be hidden by
later output; network assertions did not compare actual service membership;
and the concurrent proof test only used a single pair. The initial multi-
instance check also did not require successful protected responses from both
replicas. Those results are historical and are not treated as validation of
the remediated checks.

### Newly executed tests

| Test / command | Exit | Result |
|---|---:|---|
| `node --check .\client\validate.js` | 0 | **PASS** — client syntax valid |
| Windows PowerShell 5.1 `[System.Management.Automation.Language.Parser]::ParseFile($scriptFile, [ref]$tokens, [ref]$parseErrors) \| Out-Null` on `scripts\validate.ps1`, followed by checking `$parseErrors.Count` | 0 | **PASS** — no syntax errors |
| `docker compose --env-file .env -f compose.yaml config -q` | 0 | **PASS** |
| `docker compose --env-file .env -f compose.yaml -f compose.multi.yaml config -q` | 0 | **PASS** |
| `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1` | 0 | **PASS** — full suite completed and its project was removed |
| `powershell.exe -NoProfile -Command <Docker shim>; .\scripts\validate.ps1 -SkipBuild` in a Windows PowerShell 5.1 child process; shim performed real `compose down` then returned simulated exit 73 | 1 | **PASS (expected failure)** — full suite completed before cleanup failure; uncaught cleanup error made the child process exit 1 |
| Windows PowerShell 5.1 harness invoked `.\scripts\validate.ps1 -SkipBuild` with the first no-network identity helper returning simulated exit 19 and teardown returning simulated exit 73 after real cleanup | 1 | **PASS (expected failure)** — the original UID-resolution validation error remained the thrown error; cleanup failure was separately warned |
| `docker ps -aq --filter label=com.docker.compose.project=<simulated-project>` for both failure simulations | 0 | **PASS** — no test containers remained |

The cleanup simulations deliberately produce exit 1; that nonzero exit is the
expected result, not a failed runtime assertion. Both shims delegated the
teardown to Docker Compose before simulating its nonzero exit. The cleanup-only
simulation confirmed the suite completed before the injected teardown error
and verified that no test containers remained. The simulations used
`-SkipBuild`, which omits Compose's explicit `--build` flag; Compose
nevertheless built images missing from the local cache.

The remediated full run additionally observed:

- Effective UID `33` for `33:33` and `www-data`; UID `0` for `0:1000`,
  `root:1000`, `root`, and `0`.
- Compose-derived network policy and actual inspected memberships for every
  project container, including completed one-shot services. Expected
  membership is `app: app/nginx/proxy`, `database: app/bootstrap/database`,
  `cache: app/bootstrap/redis`, and `edge: client/proxy`. The `export-ca`
  service's `network_mode: none` was checked against the resolved Compose
  configuration.
- Twelve successful protected requests returned responses from both app
  replicas; the 16-request identical-proof burst returned exactly one `200`
  and fifteen `409` responses; cross-instance replay returned `409`; and the
  shared challenge limiter returned `429` on request 16.
- All service-log and image-history secret checks completed successfully.

The request burst uses `Promise.all` to create client-side overlap. It does
not instrument or guarantee overlap inside the server-side verification and
challenge-consumption critical section; no deterministic race claim is made.

## Inspection findings

- The production-demo directory has no top-level README. Its `app/README.md`
  is the generic Laravel scaffold README. Deployment instructions were read
  from [`docs/deployment/production-demo.md`](../../docs/deployment/production-demo.md)
  and the deployment architecture guide.
- Compose references were checked against the local Laravel app configuration
  and `packages/laravel-server`: the configured database connection, Redis
  rate-limit driver, challenge lifetime, request-size limits, and rate-limit
  values map to options consumed by the MKAP Laravel server implementation.
- No production-service/configuration defect was confirmed during runtime
  testing.

## Commands and exit codes

Run from the repository root unless noted:

| Command | Exit | Result |
|---|---:|---|
| `docker version` | 0 | Engine reachable; Docker Desktop 4.99.0 / Engine 29.9.3 |
| `docker compose version` | 0 | Compose v5.7.0 available |
| `docker info --format 'OSType={{.OSType}} ServerVersion={{.ServerVersion}} DockerRootDir={{.DockerRootDir}}'` | 0 | Linux engine available |
| `docker system df` | 0 | Docker storage inventory obtained |
| `node --check .\client\validate.js` (from `packages\production-demo`) | 0 | Client validation script syntax valid |
| `docker compose --env-file .env -f compose.yaml config -q` (from `packages\production-demo`) | 0 | Single-instance Compose configuration valid |
| `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1` (from `packages\production-demo`) | 0 | Full deployed-container validation passed |

The full script built the images, started the services under a unique project,
ran the checks below against those containers, then removed that project's
resources. A focused Compose run also validated the two-replica overlay
configuration (`docker compose ... -f compose.multi.yaml config -q`, exit 0).

## Runtime results

| Check | Result and observed evidence |
|---|---|
| Compose configuration | **PASS** — `config -q` exit 0 |
| Image builds | **PASS** — all Compose service images built successfully; no publish |
| Startup and health | **PASS** — database, Redis, app, Nginx, and proxy became healthy; bootstrap/export-CA completed successfully and client started |
| HTTPS and redirect | **PASS** — HTTP returned permanent redirect (308); verified HTTPS health returned 200 with the locally exported CA |
| Successful authentication | **PASS** — protected request returned 200 |
| Invalid proof | **PASS** — rejected with 401 |
| Expired challenge | **PASS** — rejected with 401 |
| Replay protection | **PASS** — replay returned 409 after app restart and through the other replica |
| Concurrent replay | **PASS** — a 16-request identical-proof burst produced one 200 and fifteen 409 responses; it does not prove deterministic server-side critical-section overlap |
| Authentication through two app replicas | **PASS** — after strengthening the validator, 12 authenticated requests returned 200 and protected responses came from both replica identities |
| Shared rate limit | **PASS** — the challenge limit returned 429 on request 16; the validation script observed rate-limit requests reaching both app replicas |
| App/export persistence | **PASS** — replay state remained consumed after app restart; protected export remained present |
| Redis restart persistence | **PASS** — rate counter remained enforced with 429 after Redis container restart |
| Database outage/recovery | **PASS** — outage failed closed with 500; recovery and database restart returned successful authenticated requests (200) |
| Redis outage/recovery | **PASS** — outage failed closed with 500; restored Redis returned successful authentication (200) |
| Request-size restrictions | **PASS** — oversized challenge and authenticated request bodies each returned 413 |
| Non-root execution | **PASS** — runtime UIDs matched configured non-root IDs; `33:33` and `www-data` resolved to UID 33, while `0:1000`, `root:1000`, `root`, and `0` resolved to UID 0; bootstrap and export-CA completed as non-root configured users |
| Network exposure | **PASS** — only proxy ports were published, both on loopback; actual membership of all project containers matched Compose; database/cache membership was restricted to app/bootstrap/database and app/bootstrap/redis respectively; proxy/client had only app+edge and edge connections respectively; app/database/cache networks were internal; export-CA used `network_mode: none` |
| Secret leakage | **PASS** — scanned logs for all services, including bootstrap and export-CA, for generated secrets, client secrets, challenge responses, and proofs; none found |
| Image history leakage | **PASS** — generated secret values were not found in built image histories |
| Test cleanup | **PASS** — unique project containers, networks, and volumes were removed; simulated teardown failure returned nonzero, and a simultaneous validation failure remained the primary error |

## Defects and corrections

1. **Multi-instance check could falsely pass.** The original validator reported
   success even when all successful protected responses came from one replica.
   A focused two-replica run reproduced this: two replicas were healthy and
   Nginx had both upstream addresses, but the client observed only one
   protected-response identity. This was a validation coverage defect, not
   evidence of a service failure.
   - Updated `client/validate.js` to probe the deployed Laravel `/up` route
     between authenticated requests and require successful protected
     responses from both replicas.
   - Updated `scripts/validate.ps1` to require rate-limit traffic to reach both
     app replica addresses.
   - The revised full suite passed: 12 protected responses covered two
     identities, and shared rate-limit traffic reached both replicas.

2. **Boundary checks omitted one-shot services.** The original validation did
   not include bootstrap/export-CA in non-root/port checks or log scanning.
   - Updated `scripts/validate.ps1` to verify their successful completion and
     configured non-root users, check host-port bindings for all non-proxy
     services, assert app/database/cache networks are internal, and scan logs
     from every service.
   - The revised full suite passed these checks.

An intermediate version of the new multi-instance probe used `/`, which
returned HTTP 403 in that run. The probe was changed to `/up`, whose HTTP 200
behavior is part of the deployment check; the final full run passed. No
production endpoint or security control was changed to obtain a pass.

## Files changed

- `packages/production-demo/client/validate.js` — require authenticated
  protected responses from both replicas.
- `packages/production-demo/scripts/validate.ps1` — extend runtime checks for
  one-shot services, network boundaries, replica-wide rate-limit traffic, and
  all service logs.
- `docs/deployment/production-demo.md` — replace the prior validation claim
  with a link to this run's report.
- `packages/production-demo/RUNTIME-VALIDATION-REPORT.md` — this report.

## Multi-instance assessment

**PASS for two app replicas on this single Docker host for the tested
scenarios:** successful authentication responses came from both replicas;
replay state was shared; a consumed proof was rejected through the other
replica; and shared Redis rate limiting was observed across both replicas.

This does not establish multi-host support, high availability, failover,
capacity, resilience to host loss, or production suitability.

## Not run / remaining blockers

- **NOT RUN:** execution under the documented PowerShell 7 runtime; it was not
  installed. The parser, full run, and cleanup simulations were executed with
  Windows PowerShell 5.1.
- **NOT RUN:** multi-host deployment, external secret/KMS integration, public
  certificate management, host-loss/failover behavior, or independent
  cryptographic/security review.
- **NOT RUN:** production-readiness, certification, or exhaustive security
  testing.

The demo remains under development and is local-only. It still uses
single-host Docker networks and volumes, local mounted secrets, a local
self-generated CA, and single MySQL/Redis instances. It does not validate
multi-host storage, backend TLS, Redis/MySQL failover, external key management,
or deployment hardening for a public service. Do not interpret these runtime
passes as production readiness or independent security approval.
