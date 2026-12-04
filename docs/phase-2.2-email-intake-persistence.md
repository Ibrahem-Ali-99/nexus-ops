# Phase 2.2 — Email Intake Persistence, Idempotency and Audit Logging

## Implementation

The existing `NEXUS OPS | Email Intake` workflow (`I724WXSqjLtgj8KI`) was extended in place. Phase 2.1 normalization, validation, error codes, valid/invalid routing, Manual Trigger, and synthetic generator are preserved. The workflow remains inactive and unpublished.

```text
Manual Trigger
  -> Generate Sample Email
  -> Normalize & Validate Email
  -> Route Valid vs Invalid Email
       valid   -> Format Valid Email Output
               -> Persist Valid Email (PostgreSQL, parameterized)
               -> Format Persisted Email Result
       invalid -> Format Invalid Email Output
               -> Record Rejected Input (PostgreSQL, parameterized)
               -> Format Rejected Email Result
```

The PostgreSQL nodes use the manually created `NEXUS OPS PostgreSQL` credential. Database errors continue through the normal output with an error payload; the final formatter converts them to `status: database_failure` and `DATABASE_WRITE_FAILED`, so a database error cannot be reported as accepted, duplicate, or rejected.

## Workflow nodes

- `When clicking ‘Execute workflow’`
- `Generate Sample Email`
- `Normalize & Validate Email`
- `Route Valid vs Invalid Email`
- `Format Valid Email Output`
- `Persist Valid Email`
- `Format Persisted Email Result`
- `Format Invalid Email Output`
- `Record Rejected Input`
- `Format Rejected Email Result`
- `Phase 2.1 Notes`
- `Output Contract`
- `Phase 2.2 Persistence Notes`

Final statuses are `accepted`, `duplicate`, `rejected`, and `database_failure`. Valid-email persistence calls `nexus_ops.persist_valid_email` and rejection logging calls `nexus_ops.record_rejected_input`. Both calls use `$1`-style PostgreSQL parameters through the native Postgres node.

## Verified tests

All assertions used native n8n testing plus native execution-data reads and direct reads from the isolated `nexus_ops` schema. No n8n internal tables were accessed.

| Test | Workflow result | Database verification |
|---|---|---|
| Successful persistence | `accepted` | One `incoming_emails` row and one `email_persisted/accepted` event |
| Duplicate submission | `duplicate` | Original row unchanged; one `email_duplicate/duplicate` event added |
| Concurrent duplicate submissions | One `accepted`, one `duplicate` | Exactly one business row; one persisted and one duplicate event |
| Multiple distinct emails | Two `accepted` results | Two separate business rows |
| Invalid sender | `rejected`, `INVALID_SENDER_EMAIL` | One rejected-input row and one `email_rejected/rejected` event |
| Database failure | `database_failure`, `DATABASE_WRITE_FAILED` | No successful persistence reported; failure grant was restored afterward |
| PostgreSQL restart | Row remained after restart | Business row, audit event, and role grants survived restart |
| Phase 2.1 regression suite | 7/7 passed | Valid sales, missing ID, invalid sender, invalid timestamp, whitespace-only ID, attachment flag type, and empty subject behaved as expected |

The verified concurrent executions returned IDs 12 and 13. Regression executions were 19–25. Synthetic records were deleted after verification; final counts for all test sources were zero.

## Security and limitations

- The workflow export contains only the PostgreSQL credential reference (ID/name), never its secret.
- Email bodies are persisted only for valid emails. Rejected-input and processing-event records contain validation metadata, not message bodies or sender addresses.
- The sender check remains the pragmatic Phase 2.1 shape check rather than a full RFC mailbox parser.
- Database failures are surfaced with a safe node error description when available; no retry policy is enabled, avoiding duplicate retry side effects.
- The workflow is still Manual Trigger-driven and inactive. Production email-provider integration and activation are outside Phase 2.2.

## Files

- `workflows/nexus-ops-email-intake-phase-2.2.json`: sanitized native workflow export.
- `docs/phase-2.2-database-preparation.md`: schema, role, migration, and credential preparation.
- `database/migrations/001_nexus_ops_phase_2_2.sql`: versioned isolated-schema migration.
