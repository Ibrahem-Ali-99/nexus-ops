# Phase 3C.6 — Live Telegram Reliability Verification

## Verification scope and safety state

The controlled live callback test used synthetic approval request `34` in the
previously authorized private chat. Gmail Ingestion and Notification Dispatch
remained inactive. Telegram Update Polling was deactivated immediately after
the evidence was collected. No ATLAS workflow or business record was changed.

Migration 008 was applied with a verified checksum before the test. The
published Approval Processing version was `5f839701-f22f-4556-b6ac-e7113a8e4b0e`.
The published Polling version was
`3d088bb9-26ae-483d-98c4-06c0e6fb8453`.

## Actual callback result

- Request `34` transitioned from `pending` to `approved` at
  `2026-11-29 11:10:31.703045Z`.
- PostgreSQL approval audit event `54` records one `approved` decision from
  Telegram. The request has exactly one decision event and zero `replayed`
  events.
- Approval execution `218` completed successfully. Telegram callback
  acknowledgement returned `{ ok: true, result: true }`; operational telemetry
  event `9` recorded `callback_acknowledged`.
- Callback-to-decision latency, measured from operational event `9` to approval
  event `54`, was `12.705 ms`.

## Reliability findings

The business decision was protected correctly, but Phase 3C.6 is not fully
complete because the polling offset did not advance.

- Initial persisted offset: `253786966`.
- Callback `update_id`: `253786968`.
- Expected next offset: `253786969`.
- Actual persisted offset after processing: `253786966`.
- The latest sampled polling execution received the Approval Processing result
  (`resolution: replayed`) instead of the original split update. The batch
  validator therefore emitted `INVALID_DURABLE_UPDATE_ID:0` and routed to
  `Record Invalid Telegram Update` rather than advancing the offset.
- The same update was retried repeatedly while polling remained active. Across
  the test, migration-008 telemetry recorded 4 successful acknowledgement
  attempts, 16 `TELEGRAM_CALLBACK_QUERY_EXPIRED_OR_INVALID` acknowledgement
  failures, and 20 `INVALID_TELEGRAM_UPDATE_ID` events.
- No second business decision was created. No `offset_advance_failed` or
  `polling_error` events were recorded, no NaN offset was persisted, and no
  polling lease remained unresolved after deactivation.

## Root cause and blocker

The `Execute Sub-workflow` node returns the child workflow's final resolver
output. That output does not carry the original Telegram `update_id`, so the
parent `Validate Durable Update Batch` node cannot derive the batch offset.
Replay protection prevented a duplicate approval, but the update remained
unacknowledged at the durable polling-offset layer and Telegram acknowledgement
attempts continued until polling was stopped.

Phase 3C.6 is therefore **not fully complete**. Polling must remain inactive
until the parent workflow preserves the original update identifiers across the
subworkflow boundary, validates the repaired graph, and passes a new controlled
live callback test with offset persistence.

## Final workflow state

- Telegram Approval Processing: published and active.
- Telegram Update Polling: published version retained, deactivated after the
  test.
- Telegram Notification Dispatch: inactive.
- Gmail Ingestion: inactive.
- ATLAS: untouched.
