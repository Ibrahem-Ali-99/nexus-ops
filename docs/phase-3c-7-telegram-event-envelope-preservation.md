# Phase 3C.7 — Telegram Event Envelope Preservation and Polling Reliability

## Scope and safety state

Phase 3C.7 corrects the Phase 3C.6 native failure in which the Approval
Processing subworkflow returned only its resolver result and dropped the
original Telegram `update_id`. The corrected Approval Processing workflow is
published and active because it is a callable subworkflow. Telegram Update
Polling remains inactive; Notification Dispatch and Gmail Ingestion remain
inactive. No new live notification was sent, no credentials were exposed, and
ATLAS was not modified.

## Root cause

The n8n `Execute Sub-workflow` node returned the child workflow's final item.
Before this change, that item contained `resolution`, `resulting_state`, and
`approval_event_id`, but not the `update_id` from the parent polling batch.
The parent validator therefore received no durable event identity and the
offset path failed closed. Phase 3C.6 correctly protected the approval
decision, but the same callback was repeatedly reprocessed while the offset
remained at `253786966`.

## Contract and correction

The Approval Processing subworkflow now ends with `Build Telegram Event
Envelope`, after the atomic resolver and both acknowledgement telemetry
branches. It returns the explicit contract below on every durable callback:

- `schema_version`: `nexus.ops.telegram.event.v1`
- `event_type`: `telegram_callback_processed`
- `update_id`: the original non-negative safe-integer Telegram update ID
- `processing_outcome`: resolver outcome such as `accepted`, `terminal`,
  `replayed`, `unauthorized`, `invalid_token`, or `expired`
- `durability_status`: `durable` only for outcomes safe to checkpoint;
  otherwise `unresolved`
- `acknowledgement_status`: `acknowledged` or `failed`
- `correlation`: callback query ID, approval ID, and replay correlation ID

The parent `Validate Durable Update Batch` node now:

1. captures the original IDs from `Split Telegram Updates`;
2. requires one returned item per original item;
3. requires a durable event envelope and a valid returned ID for every item;
4. compares the original and returned ID multisets, including duplicates; and
5. advances only after the complete correlated batch is durable.

Missing IDs are never inferred and zero is never substituted. A missing child
item, unresolved envelope, or correlation mismatch routes to the existing
invalid-update path and cannot reach the offset-advance node.

## Native n8n execution evidence

The tests used the real inactive parent workflow with pinned Telegram API input
only. PostgreSQL claim, lease, split, Execute Sub-workflow, published Approval
Processing, envelope validation, and offset functions executed natively.

### Single update (final published version)

- After the final parser hardening was synchronized and published, parent
  execution `265` succeeded from `2026-11-29T11:37:41.352Z` to
  `11:37:41.703Z` (351 ms end-to-end).
- Child execution `266` of the newly published Approval Processing version
  succeeded in 298 ms.
- The child returned `update_id=253786968`, `processing_outcome=terminal`,
  `durability_status=durable`, and `acknowledgement_status=failed`.
- The parent emitted a batch envelope for `[253786968]` with
  `next_update_offset=253786969` and executed `Advance Offset After Durable
  Handling` successfully.

### Multi-update batch

Execution `259` processed two already-handled replay fixtures with
`update_id=253786968` and completed successfully. Both child outputs preserved
the event envelope; the parent observed two returned items, correlated the ID
multiset `[253786968, 253786968]`, and executed the advance function with
`next_update_offset=253786969`. Because that value was already persisted, the
monotonic database guard left the offset unchanged.

Future synthetic IDs were not used: the native safety guard correctly rejected
an attempted test that could have advanced the real consumer past unverified
live updates.

### Partially failed batch

Execution `262` contained one valid replay callback and one malformed callback.
The valid child preserved its durable envelope; the malformed child produced no
subworkflow result. The parent validator reported
`MISSING_EVENT_ENVELOPE:1`, routed to `Record Invalid Telegram Update`, and did
not execute `Advance Offset After Durable Handling`. PostgreSQL confirmed that
the offset stayed at `253786969` and the lease was clear after execution.

## PostgreSQL and telemetry results

The actual persisted state after the native tests is:

- Request `34`: `approved`.
- Expiration: `2026-11-29 12:06:20.552786+00`.
- Original live audit event `54`: the sole `approved` decision.
- Decision count: exactly one `approved`; zero `rejected` or `review` decisions.
- Replay protection: four `replayed` audit events were created by the safe
  native replay tests; none changed the decision state.
- Polling offset: `253786969`, persisted by the native parent path.
- Polling lease: no `lease_token` or `lease_until` remains.
- No negative or NaN offset was persisted. The offset column is PostgreSQL
  `BIGINT`; the validator rejects unsafe or missing IDs before the advance node.

Migration 008 telemetry recorded the expected synthetic acknowledgement
failure for the fabricated callback query with error code
`TELEGRAM_CALLBACK_QUERY_EXPIRED_OR_INVALID`. This is non-blocking and does not
undo a durable resolver result. The partial-batch test recorded one
`invalid_update` event with a null update ID and error code
`INVALID_TELEGRAM_UPDATE_ID`; this is the intended redacted failure telemetry,
not an offset value and not an offset advance. No `offset_advance_failed` or
`polling_error` event was introduced by Phase 3C.7.

The live callback latency measured in Phase 3C.6 was 12.705 ms from successful
acknowledgement telemetry to the approval audit event. The Phase 3C.7 native
parent replay took 384 ms end-to-end, including a 327 ms child execution; no
additional live notification or live approval callback was performed.

## Regression and parity verification

- Phase 3C.7 envelope unit checks passed, including reordered batches,
  duplicate IDs, missing child output, unresolved outcomes, missing envelope
  IDs, and the published subworkflow connection.
- The Phase 3C.5 unit and rollback-only PostgreSQL reliability suite passed.
- The Phase 3B rollback-only approval, authorization, expiry, replay, outbox,
  single-consumer, offset-recovery, and restart-persistence suite passed.
- Native workflow validation passed for the corrected Approval Processing
  workflow (8 nodes) and polling draft (13 node configurations).
- Repository exports and native instance parity match by node names, node
  types after normalizing the custom polling-node alias, connections, and the
  envelope/validator behavior. The local exports are:
  `workflows/nexus-ops-telegram-approval-processing-phase-3b.json` and
  `workflows/nexus-ops-telegram-update-polling-phase-3b.json`.
- Published Approval Processing version:
  `ffa84e60-670e-4b11-9a5f-b02ee52fe8d0`.
- Polling draft version:
  `70f9ac8e-31b6-4211-ac37-1e8e5bc261c7`; it remains unpublished and inactive.

## Final status and remaining defects

The required Phase 3C.7 native proof is complete: the original event ID
survives the parent-to-subworkflow boundary and the expected offset is
persisted through the native parent path. No Phase 3C.7 defect remains.

The prior Phase 3C.6 live callback acknowledgement remains the historical
source of the recorded stale-query telemetry; the current phase deliberately
did not send another live notification. A future controlled live test may be
performed separately if desired, but polling is intentionally left inactive
here.

Final workflow state:

- Telegram Approval Processing: published and active as a callable
  subworkflow.
- Telegram Update Polling: inactive.
- Telegram Notification Dispatch: inactive.
- Gmail Ingestion: inactive.
- ATLAS: untouched.
