# Deployment Security Checklist

This checklist distinguishes source-level mechanisms from deployment evidence.
No item below is evidence that MKAP is production-ready.

| Control | Source status | Deployment evidence |
|---|---|---|
| HTTPS required by supported Node client by default | Implemented in SDK source | Not tested through a production proxy |
| HTTPS termination and plaintext redirect | No production proxy configuration | Not implemented |
| Master key kept separate from database | Provider interface required | No KMS/provider adapter or container secret test |
| Export wrapping key distinct from master key | Separate type and provider interface | Key delivery, rotation, and revocation not tested operationally |
| No credentials committed or embedded in images | No deployment image exists | Cannot verify image build or secret mounts |
| Production-safe environment template | Placeholder template only | Not wired to a runnable Compose stack |
| Challenge/authenticated request size limits | Laravel config and controller limits exist | Proxy/PHP limits and deployed rejection not tested |
| Short-lived challenge | Configurable, default 30 seconds; valid 1–3600 | Expiry only tested in package-level tests |
| Replay protection | Persistent conditional database consume | Cross-worker and production database concurrency not tested |
| Shared atomic rate limit | Optional Redis Lua fixed-window driver | Redis concurrency and cross-instance behavior not tested |
| Persistent database and export storage | Laravel uses PDO; export command writes a file | Compose volumes, backup, restore, and restart tests absent |
| Non-root containers | No production image | Not verified |
| Restricted public network exposure | No production Compose/proxy | Not verified |
| Secure logs | Existing code avoids printing export secret values in normal commands | Deployed stdout/stderr/application/audit scan absent |
| Database/backend outage handling | Operations surface errors | Deployed outage and fail-closed behavior not tested |
| Independent security review | Not completed | Open gate |

## Required deployment checks

- [ ] Terminate TLS at the configured proxy and verify the client rejects an
  invalid or untrusted certificate.
- [ ] Expose only required public ports; keep the database, Redis, application,
  and export storage private.
- [ ] Mount secrets from an orchestrator secret manager or external KMS. Do not
  use committed `.env` values or image build arguments for credentials.
- [ ] Confirm the server master key and client export-wrapping key are different
  keys with separately managed versions.
- [ ] Set `MKAP_RATE_LIMITER_DRIVER=redis`; confirm all workers use the same
  protected Redis connection and that an outage causes request failure rather
  than fallback to an in-memory limiter.
- [ ] Verify the production database migration, timestamp semantics, challenge
  persistence, and one-time conditional consume on the selected driver.
- [ ] Send identical valid challenges concurrently to separate workers; exactly
  one request must authenticate.
- [ ] Confirm app, proxy, and command logs do not include key bytes, wrapping
  keys, full exports, proofs, or challenge nonces.
- [ ] Test database and Redis outages, restart persistence, backup, restore,
  key rotation, and recovery procedures.
- [ ] Obtain an independent security review of the protocol, cryptography, key
  lifecycle, and deployment.

The tests in this repository do not currently close these deployment gates.
