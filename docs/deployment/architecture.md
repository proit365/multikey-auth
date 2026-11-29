# Deployment Architecture

## Status and scope

The diagram below records the requested target topology, **not an implemented
or tested deployment**. There is currently no production Compose file in this
repository. The existing [local Docker demo](../../packages/docker-demo/)
remains separate and is not an acceptable substitute.

```mermaid
flowchart LR
    C[Supported MKAP client]
    P[HTTPS reverse proxy]
    A1[Laravel MKAP instance]
    A2[Optional second Laravel instance]
    DB[(Persistent shared database)]
    R[(Shared Redis atomic limiter)]
    KMS[External master-key and export-key providers]
    E[(Protected export storage)]

    C -->|HTTPS: challenge and proof| P
    P -->|Private network| A1
    P -->|Private network, optional| A2
    A1 --> DB
    A2 --> DB
    A1 --> R
    A2 --> R
    A1 --> KMS
    A2 --> KMS
    A1 -->|AES-256-GCM protected export| E
    C -->|Protected export + separately provisioned wrapping key| E
```

## Service responsibilities in the proposed design

| Service | Responsibility | Current status |
|---|---|---|
| Client | Loads a protected export and performs challenge-response requests | Local SDK source supports this; no deployment client container is supplied |
| Reverse proxy | TLS termination, HTTPS redirect, body-size limit, and forwarding | Not implemented in a production Compose project |
| Laravel MKAP server | Challenge issuance, middleware verification, and key management | Laravel package exists; production app image and providers are not supplied |
| Database | Durable keys, pools, challenges, and one-time challenge consumption | PDO-backed Laravel integration exists; target database deployment is untested |
| Redis | Atomic shared rate-limit counter | Source driver exists; multi-worker Redis test is not run |
| Secret providers | Supply distinct master and export-wrapping keys | Interfaces exist; no external KMS adapter is included |
| Export storage | Persist protected client export for secure delivery | No production volume or access-control configuration is supplied |

## Network and data flow

The intended public surface is HTTPS at the reverse proxy only. Database,
Redis, application workers, and export storage should remain on private
networks. The client requests a challenge over HTTPS, then sends the proof for
the exact method, target, and body. Each worker reads and consumes the
challenge through the shared database and uses the shared Redis rate limiter.

This data flow has **not** been validated across containers or workers.
Database/proxy compatibility, trusted-proxy headers, certificate validation,
and shared-volume permissions remain open deployment checks.

## Deployment scenarios

- **Single server:** Not implemented. No Laravel app image, Compose stack,
  certificate provisioning, or clean-environment run is included.
- **Multiple instances:** Not verified. The source has a persistent conditional
  challenge-consume operation and an atomic Redis limiter, but the Laravel
  package's existing multi-worker and database-driver tests do not demonstrate
  cross-instance behavior. Load balancing must remain disabled until a
  concurrent replay test proves exactly one acceptance and shared rate-limit
  enforcement.
