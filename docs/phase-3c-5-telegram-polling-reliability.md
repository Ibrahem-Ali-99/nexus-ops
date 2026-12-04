# Phase 3C.5 — Telegram Polling Reliability

## Scope and safety state

This change hardens Telegram polling and callback acknowledgement without activating polling or sending another notification. Gmail Ingestion remains inactive. No ATLAS workflow or record was changed.

## Evidence from the live approval test

The investigation used native n8n execution data:

- Polling execution `177` failed at `Advance Offset After Durable Handling` with PostgreSQL `invalid input syntax for type bigint: "NaN"`. `Split Telegram Updates` emitted the update under `result`, while the advance expression read a nonexistent top-level `update_id`. `Number(undefined) + 1` produced `NaN`.
- Polling execution `169` contained a batch with two updates and reached the approval subworkflow. This confirmed that identifier preservation must be explicit for each split item rather than inferred from the parent response.
- Approval execution `171` parsed update `253786967` and callback query `7091481679394486215`; PostgreSQL accepted approval request 27 and produced `approval_event_id=42`. Telegram then returned `Bad Request: query is too old and response timeout expired or query ID is invalid`.
- Approval execution `175` replayed the same callback. PostgreSQL returned `resolution=replayed` and no new approval event. Telegram returned the same stale-query error. No second business decision occurred.

The native Telegram node definition confirms that `answerQuery` uses `queryId` and `additionalFields`. The existing mapping was therefore correct; the failure was temporal. The database decision had already completed before Telegram rejected the expired callback acknowledgement.

## Implemented controls

### Polling

- The schedule remains inactive and is configured for a five-second cadence when explicitly enabled.
- The polling lease is 15 seconds and continues to provide single-consumer protection.
- `Normalize and Order Telegram Updates` validates every `update_id` as a non-negative safe integer and sorts a batch before splitting it.
- `Validate Durable Update Batch` validates every processed split item and derives one `next_update_offset = max(update_id) + 1` only after the complete batch has returned from the approval subworkflow. This matches the database function's lease-finalizing behavior and prevents a second item in the same batch from losing its lease.
- Invalid or missing identifiers are rejected, recorded as redacted operational events, and release the lease without advancing.
- Offset advancement occurs only after the approval subworkflow returns successfully. The database function remains the monotonic guard against lower or out-of-order offsets.
- The poll timeout is four seconds, preserving room inside the lease window for durable handling.

### Callback acknowledgement

- `query_id` and `update_id` are carried from parsing through the acknowledgement telemetry and approval-resolution branches.
- The Telegram node acknowledges with the native `queryId` mapping and a minimal non-sensitive response.
- The acknowledgement node uses an error output. Success and failure are recorded separately in `nexus_ops.telegram_operational_events`.
- A stale or expired callback acknowledgement is non-blocking: the durable approval result remains authoritative, and a replay cannot create another approval event.
- The approval resolver continues to enforce authorization, expiration, replay protection, and atomic state transitions.

Migration `008_nexus_ops_phase_3c_5_telegram_operational_events.sql` adds the redacted operational event table and a `SECURITY DEFINER` recording function. Error messages are truncated and no bot token, email content, or callback payload is stored.

## Synthetic and regression verification

The rollback-only SQL regression covers:

- successful offset advancement;
- restart/reclaim persistence;
- monotonic protection against a lower offset;
- successful and failed structured operational-event recording.

The export-level unit regression also covers multiple updates, duplicate and out-of-order ordering, whole-batch offset derivation, missing and invalid identifiers, unsafe offsets, native callback parameter mapping, and the acknowledgement error route.

The existing migration reproducibility suite was updated for migration 008 and continues to cover fresh initialization, repeated execution, checksum validation, and upgrade of the existing database. The previous approval and migration regression suites remain required gates. Native n8n draft validation reports all 7 approval nodes and all 13 polling nodes valid; the pre-existing polling canvas ceiling warning is non-blocking.

Live Telegram acknowledgement success and stale-query responses were not re-run in this phase because polling is intentionally inactive and the user explicitly prohibited another live notification. Native parameter validation plus the actual executions above cover the mapping and failure classification; a fresh live check is the next controlled test.

## Controlled test prepared, not created

The system is ready for one new synthetic approval request with a 60-minute expiration, followed by one notification and one decision. It has not been inserted, notified, or activated in this phase.

After explicit approval, the safe sequence is:

1. Insert one synthetic request with `expires_at = now() + interval '60 minutes'` and enqueue exactly one notification outbox row.
2. Verify the request and outbox identifiers without reading unrelated business records.
3. Activate only Telegram Update Polling, confirm the lease and starting offset, then dispatch the one notification.
4. Click one inline action once; inspect the callback execution, approval event, offset, and operational acknowledgement event.
5. Deactivate Telegram Update Polling immediately after the result is verified.

Until that approval is provided, all scheduled workflows remain inactive and no live Telegram API operation is performed.
