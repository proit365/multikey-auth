# Deployment Guidance

## Before deployment

- Obtain independent security review.
- Use HTTPS for challenge and authenticated API traffic.
- Configure an external 32-byte master-key provider and a distinct external
  export-wrapping-key provider.
- Set `MKAP_RATE_LIMITER_DRIVER=redis` for the shared atomic Redis limiter;
  the default Laravel cache driver is not atomic.
- Apply request body limits at transport and application boundaries.
- Restrict development exports and remove them after use.
- Configure database timezone and backup/rotation procedures.
- Run live MySQL, Laravel, JavaScript, Flutter, and concurrent replay tests.

## Database

Apply the migration for the selected database, then verify binary and timestamp
handling. SQLite behavior does not prove MySQL behavior.

## Challenges

The Laravel adapter persists challenges in the configured database and uses a
conditional `UPDATE ... WHERE status = 'pending' AND expires_at > ?` when
consuming them. The database driver and multi-worker behavior still require
deployment-level verification. Keep challenge lifetimes short.

## Secrets

Never log complete key material or exports. Never store browser-side complete
secret pools. Use external secret storage for server master and distinct
export-wrapping keys. Protected export envelopes are implemented for PHP,
Node.js, and Dart; their deployed key distribution and rotation process still
require operational validation.
