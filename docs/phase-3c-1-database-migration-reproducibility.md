# Phase 3C.1 — Database Migration Reproducibility Fix

## Outcome

NEXUS OPS now treats database migrations as immutable, tracked releases instead of replaying every SQL file on every startup. The fix preserves existing data, credentials, roles and grants while making fresh initialization, repeated execution and legacy upgrades deterministic.

## Root cause

The previous runners sorted all four SQL files and replayed all of them on every invocation. Migration 002 replaces the `processing_events_event_type_check` constraint with the classification event set. Migration 003 later extends that same constraint with routing event types. When migration 002 was replayed after migration 003 had created routing events, PostgreSQL correctly rejected the older constraint because existing rows violated it.

This was a migration lifecycle defect, not a PostgreSQL constraint defect. `DROP CONSTRAINT IF EXISTS` only made the destructive replay look idempotent; it did not make the migration safe to run after later migrations and data had been applied.

## Implementation

Both migration runners now:

1. Create `nexus_ops.schema_migrations` if it does not exist.
2. Normalize SQL line endings to LF and record a lowercase SHA-256 checksum.
3. Apply each version once, in numeric order.
4. Skip a tracked version only after validating its filename and checksum.
5. Fail closed if an applied migration file was edited or the schema is non-contiguous.
6. Baseline pre-tracking databases by detecting the existing schema boundary and recording `applied_mode = 'baseline'` without replaying historical SQL.

The `.gitattributes` policy keeps SQL line endings stable across Windows and POSIX checkouts, so checksums are reproducible.

## Migration review

| Version | Scope | Replay risk | Lifecycle decision |
|---|---|---|---|
| 001 | Foundation, role, schema, persistence functions | Low for objects, but role/grant replay is still unnecessary | Apply once or baseline |
| 002 | Classification tables and processing-event constraint | High after later event rows exist | Apply once; never replay |
| 003 | Business routing tables and routing event constraint | High after routing rows exist | Apply once; never replay |
| 004 | Telegram approval/outbox/polling tables and functions | Constraint and function changes are versioned | Apply once; never replay |
| 005 | Telegram resolver chat binding | Approval decisions must match both user and private chat IDs | Apply once; never replay |
| 006 | Telegram callback-size compatibility | Use a separate exact 128-bit opaque callback token within Telegram's 64-byte limit | Apply once; never replay |
| 007 | Telegram callback-token default | Preserve legacy approval inserts by generating callback tokens in PostgreSQL | Apply once; never replay |
| 008 | Telegram operational events | Redacted durable telemetry for callback acknowledgements and polling failures | Apply once; never replay |

## Validation commands

From the repository root, with the NEXUS OPS PostgreSQL service running:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\apply-nexus-ops-migrations.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\apply-nexus-ops-migrations.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-migration-reproducibility.ps1
```

The reproducibility script creates explicitly named temporary databases inside the existing PostgreSQL service, exercises fresh initialization, repeat execution and a legacy upgrade, verifies preservation of a synthetic row, and removes only those temporary databases. It does not reset or delete Docker volumes.

For POSIX environments:

```bash
./scripts/apply-nexus-ops-migrations.sh
./scripts/apply-nexus-ops-migrations.sh
```

## Safety boundaries

- No migration resets or deletes existing NEXUS OPS volumes.
- Application credentials and encryption keys are not changed.
- ATLAS is outside this repository and is not touched.
- Gmail Ingestion and Telegram scheduled workflows remain inactive.
- This change does not create a Telegram credential, call Telegram, or activate a workflow.
