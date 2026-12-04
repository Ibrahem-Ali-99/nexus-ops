# Phase 4E.3 — Routing Correction Function Fix and Controlled Live Recovery

## Scope and safety

Migration `032_nexus_ops_phase_4e_3_routing_correction_function_fix.sql` corrects the function introduced by migration 031 without modifying migration 031. The correction function now qualifies every table column and update target, while retaining its atomic transaction, idempotency key, audit event, `SECURITY DEFINER` boundary, and application-role-only `EXECUTE` grant.

Gmail Ingestion remained inactive. Notification Dispatch and Telegram Update Polling remained inactive. No email was resent, no unrelated Gmail message was accessed, no payment or irreversible action was performed, and no ATLAS record was modified.

## Regression evidence

- Fresh isolated installation: migrations 001–032 applied successfully.
- Repeat installation: migrations 001–032 skipped with checksum verification.
- Upgrade from version 031: migration 032 applied; a pre-existing sentinel email remained present.
- Atomic rollback: synthetic correction for incoming email 56 returned `applied` inside a transaction, then rollback left no correction, task mutation, or audit event.
- Commit and replay: synthetic correction for incoming email 58 created one correction and one `routing_superseded` event; replay returned `idempotent` and created no second row.
- Least privilege: application role has `EXECUTE` on the correction function and no direct `SELECT` privilege on `operations_tasks`.
- Live target preflight: migration version 32; target invoice absent; deferred synthetic outbox rows remained unavailable until 2999; no polling lease; Gmail Ingestion, Dispatch and Polling inactive.

## Controlled live recovery

The manual recovery execution was `1294` (started `2026-11-29T18:48:19.880Z`, stopped `2026-11-29T18:48:38.152Z`). Its native selective-retrieval child execution was `1295` and succeeded (started `2026-11-29T18:48:19.939Z`, stopped `2026-11-29T18:48:38.124Z`). The Gmail metadata request confirmed the exact `NEXUS_OPS_TEST` label and the nested PDF part. The attachment API request retrieved only that PDF; the two text parts were recorded as skipped unrelated parts.

The downloaded document SHA-256 matched the checked-in Phase 4E fixture. The persisted target state was:

- Invoice `INV-4E-LIVE-0001`, invoice ID 97, supplier `ACME Industrial Supplies Ltd`, PO `PO-4D1-1001`, USD 265.50.
- Validation `valid`; processing `validated`; extraction confidence `1.0000`; reconciliation `matched` with database latency 10 ms.
- Exactly one invoice, one invoice-approval link, one pending approval (approval ID 73), and one pending notification (notification ID 68).
- One routing correction (correction ID 4) superseded the historical operations route for task 5; task 5 and notification 67 were preserved.
- No finance request was created for incoming email 76 and no duplicate operations task was created.

Measured native timings were approximately 1.804 s for Gmail metadata retrieval, 0.700 s for attachment retrieval, 0.007 s for decode/signature validation, 18.185 s for the selective child workflow, and 18.272 s for the parent execution.

## Remaining blocker

The recovery wrapper failed after the successful child workflow in `Summarize Controlled Recovery Envelope` with `Cannot read properties of undefined (reading 'pairedItem')`. The child returns one result per MIME part, while the wrapper summary assumes a single item. Therefore Notification Dispatch and Telegram Polling were not activated, and no Telegram delivery occurred. The invoice remains pending for a later controlled delivery/approval step.

The manual recovery draft remains intentionally uncommitted and inactive at `workflows/nexus-ops-phase-4e-2-controlled-recovery.ts`.
