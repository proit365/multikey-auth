# MKAP Docker Compose demo

This standalone demo runs the published MKAP PHP server and Node.js client
packages in separate containers. The Node SDK makes a real challenge-response
request to the PHP server's protected order endpoint.

## Requirements

- Docker Engine with Docker Compose v2
- An internet connection for the initial image and package downloads

## Run

From this directory:

```shell
docker compose up --build --abort-on-container-exit --exit-code-from demo
```

The client container exits with a non-zero status if any check fails. Expected
checks include:

```text
PASS authenticated request: HTTP 200
PASS invalid proof rejected: HTTP 401
PASS expired challenge rejected: HTTP 401
PASS first use of challenge accepted: HTTP 200
PASS reused challenge rejected: HTTP 409
All MKAP Docker demo scenarios passed.
```

The server is published on `http://127.0.0.1:8080` for local inspection. Only
the demo runner needs to make requests for the checks above.

## Reset demo data

The server generates a fresh key pool and master key in a Docker-managed
runtime volume. They are not copied into either image. Remove the demo
containers and that volume to start with new credentials:

```shell
docker compose down --volumes --remove-orphans
```

Treat the generated client export and master key as credentials. This
development demo uses loopback HTTP, SQLite, and an in-memory client-pool
provider; do not expose it to a network or use its configuration in production.
The short challenge lifetime is set by Compose solely to make the expiry check
quick.

## Published packages used

The checked-in Composer lock file pins the PHP Core and Server packages to
published Packagist releases. `package-lock.json` pins the published npm SDK.
At initial setup, the registry versions were `proit365/multikey-auth-core
v1.0.2`, `proit365/multikey-auth-server v1.0.2`, and
`@proit365/multikey-auth 1.0.3`.

The PHP server example and SQLite schema are adapted from the
[MKAP monorepo](https://github.com/proit365/multikey-auth). The protocol has
not been independently security reviewed; passing this demo is not evidence of
production readiness.
