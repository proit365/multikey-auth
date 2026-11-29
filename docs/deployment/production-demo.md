# Production Deployment Demonstration

## Status

This repository does **not yet contain a reproducible production deployment**.
The existing [Docker demo](../../packages/docker-demo/README.md) is a local
protocol demonstration only: it uses HTTP, SQLite, and demo-only storage. It
must not be treated as a production deployment.

The requested Laravel + HTTPS proxy + persistent database + shared Redis
Compose stack and container-level validation are blocked and are not claimed
as implemented. The Docker CLI is installed in the current environment, but
the Docker Engine is unavailable. In addition, the protected-export and Redis
rate-limiter support added in this source tree has not been published as
package releases; deployed images using registry packages cannot use those
changes until release and version checks are completed.

## Current source-level capabilities

- Laravel server integration supports a configured PDO database and persists
  challenges. Challenge consumption is a conditional database update, so a
  shared database is the intended replay-state backend.
- `MKAP_RATE_LIMITER_DRIVER=redis` selects a Redis Lua-script fixed-window
  limiter. Redis errors are surfaced without a local-cache fallback.
- Protected exports use a versioned AES-256-GCM envelope. Local PHP, Node.js,
  and Dart source loaders validate the envelope and its authenticated metadata.
  The application must supply a separate export-wrapping-key provider.
- Laravel challenge and authenticated-body size limits are configurable.

These are source-level implementation facts and package tests, not evidence of
production operation, multi-worker behavior, external KMS integration, or
independent security review.

## Before a deployment can be reproduced

1. Publish and registry-verify the Laravel server, core, PHP, Node, and Dart
   package versions containing protected-export support and the Redis limiter.
2. Add a separate production Compose project with a Laravel application,
   reverse proxy with HTTPS, persistent database, shared Redis, external secret
   provider integration, and a distinct client container using a supported
   released SDK.
3. Add deployed-container validation for success, invalid proof, expiry,
   replay, HTTPS, rate limits, restart persistence, backend outages, and
   sanitized logs.
4. Run that deployment from a clean environment and preserve database-driver,
   multi-worker, backup/restore, key-rotation, and independent-review gates.

Until then, do not use the development demo or this documentation as
deployment instructions. No production deployment command or expected
container-test output is asserted here.

## Environment template

The adjacent [`.env.example`](.env.example) contains placeholders only. It is
not a ready-to-run Compose environment. Never replace placeholders with real
credentials in a tracked file.
