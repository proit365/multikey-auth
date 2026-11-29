# Deployment Architecture

This describes the separate local production-deployment demonstration in
[`packages/production-demo`](../../packages/production-demo/). It is distinct
from the existing development-only Docker project.

```mermaid
flowchart LR
    Host[Local host<br/>127.0.0.1:8080 / :8443]
    Client[Node client<br/>MKAP SDK]
    Caddy[Caddy<br/>HTTPS / local CA]
    Nginx[Nginx<br/>FastCGI load balancer]
    App1[Laravel PHP-FPM<br/>app replica 1]
    App2[Laravel PHP-FPM<br/>app replica 2 optional]
    DB[(MySQL<br/>durable challenges / keys)]
    Redis[(Redis<br/>atomic limiter + AOF)]
    Export[(Protected export volume)]
    CA[(Public local CA cert)]
    Secrets[Mounted local secret files]

    Host -->|Only loopback ports| Caddy
    Client -->|HTTPS; verifies local CA| Caddy
    Caddy -->|Private app network| Nginx
    Nginx -->|FastCGI, dynamically resolved| App1
    Nginx -->|Optional second replica| App2
    App1 -->|Private DB network| DB
    App2 -->|Private DB network| DB
    App1 -->|Private cache network| Redis
    App2 -->|Private cache network| Redis
    App1 -->|Shared persistent volume| Export
    App2 -->|Shared persistent volume| Export
    Client -->|Read-only protected export| Export
    Caddy -->|Public CA certificate copied only| CA
    Client -->|Read-only CA certificate| CA
    Secrets --> App1
    Secrets --> App2
    Secrets --> DB
    Secrets --> Redis
    Secrets --> Client
```

## Service responsibilities

| Service | Responsibility and boundary |
|---|---|
| `client` | Separate Node SDK container; reads the protected export and mounted wrapping key; has only the `edge` network |
| `proxy` | Caddy HTTPS listener and plaintext redirect; only service publishing host ports; joins `edge` and `app` networks |
| `nginx` | Nginx 1.28 FastCGI reverse proxy/load balancer; private `app` network only |
| `app` | Laravel 12/PHP-FPM; non-root; reaches MySQL and Redis on isolated networks and shares the export volume |
| `bootstrap` | One-shot, non-root schema migration and demo-data/export provisioning service; uses the DDL-capable bootstrap DB account |
| `database` | MySQL 8.4 with a persistent data volume; MySQL initialization creates a separate app account restricted to schema DML |
| `redis` | Redis 7.4 with password authentication and append-only persistence; shared Lua limiter backend |
| `export-ca` | One-shot helper that copies only Caddy's public local root certificate into a separate read-only client volume |

## Network and data flow

The client sends `POST /v1/auth/challenges` and the proof-bound protected
request over HTTPS to Caddy. Caddy redirects cleartext requests to HTTPS and
limits HTTP bodies to 2 MiB. It forwards to Nginx on a private Docker network;
Nginx applies the same body cap, forwards trusted proxy metadata, and sends
FastCGI to Laravel/PHP-FPM. Laravel enforces a 64 KiB challenge cap and a 1
MiB authenticated request cap.

The Laravel instances read the same MySQL key/pool/challenge tables. Challenge
consumption is a conditional database update, so a replay routed to another
instance sees the already-consumed state. The Redis Lua script atomically
increments and checks shared per-client counters. Application and bootstrap
containers mount the same export volume; the SDK client mounts that volume
read-only and separately receives the export-wrapping key.

## Persistent data and secrets

- `mysql_data`: encrypted-at-rest key records, pools, and replay/challenge
  state at the application layer. The container volume itself is not encrypted
  by Docker.
- `redis_data`: AOF persistence for limiter state and operational restart
  testing. Rate counters expire; Redis replication/failover is not configured.
- `export_data`: protected AES-256-GCM client export; owner-readable by the
  non-root app UID and mounted read-only in the client.
- `caddy_data` and `caddy_config`: local demo CA and Caddy state.
- `caddy_ca`: public certificate only, exported for SDK certificate
  verification.
- `secrets/`: ignored local files for the Laravel key, MySQL passwords, Redis
  password, MKAP master key, and distinct export-wrapping key.

The Compose networks `database`, `cache`, and `app` are internal. Only Caddy
publishes ports, bound to loopback. The `edge` network contains Caddy and the
test client; it has no route to MySQL or Redis.

## Deployment scenarios

### A. Single server

`compose.yaml` starts one app instance, Caddy, Nginx, MySQL, Redis, bootstrap,
and the client. Named volumes preserve database/replay, limiter, protected
export, and CA state across a normal restart. Only Caddy's loopback ports are
published.

### B. Multiple instances on one Docker host

`compose.multi.yaml` sets two replicas of the Laravel app behind the same
Nginx upstream. MySQL, Redis, and export storage are shared. The validation
suite checks load balancing, a concurrent duplicate-proof race, replay on a
different instance, and shared rate-limit state.

This does not validate multi-host deployment. Docker's local named volumes,
the local Compose secret-file mechanism, plaintext traffic between app and
backends, and the single MySQL/Redis processes all remain single-host or
single-node components.
