# Phase 3E — Controlled Live Gmail-to-Telegram Demonstration

Status: completed successfully on 2026-11-29. The evidence below is sanitized:
personal addresses, chat identifiers, callback tokens, callback-query IDs, and
credentials are intentionally omitted.

## Scope and safety

The designated Gmail message was read only through the exact
`NEXUS_OPS_TEST` label filter. Gmail was not modified. No synthetic notification
was generated, no email was sent by NEXUS OPS, no payment or irreversible action
was performed, and ATLAS was untouched.

The controlled workflows were deactivated after verification:

- Gmail Ingestion: inactive
- Telegram Notification Dispatch: inactive
- Telegram Update Polling: inactive
- Business Router and Approval Processing remain callable/published

## Execution evidence

| Stage | Workflow execution | Status | Started (UTC) | Stopped (UTC) | Latency |
| --- | ---: | --- | --- | --- | ---: |
| Gmail trigger and adapter | 362 | success | 12:40:20.097 | 12:40:30.744 | 10.647 s |
| Email Intake | 363 | success | 12:40:20.178 | 12:40:30.646 | 10.468 s |
| Local classification | 364 | success | 12:40:20.225 | 12:40:30.264 | 10.039 s |
| Business Router | 368 | success | 12:40:30.319 | 12:40:30.560 | 0.241 s |
| Telegram notification dispatch | 374 | success | 12:40:56.741 | 12:40:57.064 | 0.323 s |
| Telegram polling batch | 384 | success | 12:41:36.844 | 12:41:38.243 | 1.399 s |
| Approval Processing | 385 | success | 12:41:37.919 | 12:41:38.227 | 0.308 s |

The message was classified as finance with normal priority and model-reported
confidence 0.95. The end-to-end delay from Gmail trigger start to Telegram
provider acceptance was 36.965 seconds; the 26.278-second interval before
dispatch was the normal 30-second outbox worker schedule.

## Persisted business state

The designated message subject was `NEXUS OPS Phase 3E Test — Finance Request
Review — Internal Only`.

Exactly one row existed at each idempotency boundary:

- Incoming email `67`: one record.
- Classification result `40`: one successful result.
- Business routing attempt `34`: one successful `finance_request` route.
- Finance record `7`: one record, final state `approved_for_internal_followup`.
- Approval request `58`: one request, final state `approved`.
- Notification outbox row `48`: one row, `sent`, attempt count 1, provider message ID 11.
- Approval decision: one `approved` event, audit event `103`.

Approval audit history contained only the expected `created` and `approved`
events. No replay or duplicate decision was recorded.

## Telegram reliability evidence

The polling batch returned exactly one callback update, ID `253786973`. The
approval envelope reported:

- `processing_outcome=accepted`
- `durability_status=durable`
- `acknowledgement_status=acknowledged`
- resulting state `approved`

Telegram acknowledgement returned `ok=true`. PostgreSQL recorded operational
acknowledgement event `71` with no error code. The polling offset advanced
monotonically from `253786969` to `253786974`, and the batch validator persisted
the next offset as `update_id + 1`. No NaN, zero, or inferred update ID was
used.

After deactivation, the polling lease count was zero. All live Gmail,
notification, polling, and approval executions in the controlled window were
successful; no error or crashed execution was found.

## External-action safety

No `payments` or `outbound_emails` table exists in the NEXUS OPS schema, and no
external business action was triggered. The only state transition was the
internal finance record approval described above.

## Remaining caveat

There is no confirmed defect in this live demonstration. Gmail ingestion remains
read-only and does not apply a handled label. If the provider re-delivers the
same labeled message after a restart, PostgreSQL idempotency prevents duplicate
records, approvals, and notifications, although it may repeat provider-read or
classification work.
