# Phase 3D — End-to-End Business Notifications and Human Approvals

## Scope and safety state

Phase 3D connects the existing Email Intake and Business Router to internal
business records, approval requests, and the durable Telegram notification
outbox. All verification used synthetic inputs, pinned n8n transport nodes, or
local Ollama classification. No real Gmail message was retrieved, no live
Telegram notification was sent, no paid service or public endpoint was used,
and ATLAS was untouched.

Final workflow safety state:

- Business Router: published and active as a callable workflow.
- Email Intake: published and active as a callable/manual workflow; it has no
  scheduled trigger.
- Telegram Notification Dispatch: corrected draft synchronized but inactive.
- Telegram Update Polling: inactive.
- Gmail Ingestion: inactive.

## Business approval policy

Migration 009 adds the explicit policy matrix below. Routine internal records
are created without human approval; approval is attached to the actual
category-specific record whenever the policy requires it.

| Category | Routine behavior | Approval rule | Telegram notification |
|---|---|---|---|
| sales | Create `sales_leads` | Conditional: high/urgent, ambiguous, low-confidence, or high-risk | Yes |
| finance | Create `finance_requests` | Always | Yes |
| support | Create `support_tickets` | Conditional: high/urgent, ambiguous, low-confidence, or high-risk | Yes |
| operations | Create `operations_tasks` | Conditional: high/urgent, ambiguous, low-confidence, or high-risk | Yes |
| spam | Create reversible `spam_quarantine` | Never | Informational |
| other | Create `human_review_queue` | Always | Yes |

The existing Router policy continues to detect low confidence, `other`, and
high-risk terms such as payments, transfers, credentials, deletion, tax filing,
legal threats, and account termination. Phase 3D separates “record category”
from “approval required,” so a high-risk finance request remains a
`finance_request` with an approval rather than being incorrectly converted to a
generic review record.

## Transactional integration

Migration 009 adds:

- `business_approval_policies`;
- `business_notification_recipient_policy`;
- approval, notification, and approval-required linkage columns on
  `business_routing_attempts`;
- a unique business-record approval index;
- `persist_business_action_with_integration`, which calls the existing
  idempotent action function and, in the same PostgreSQL transaction, creates
  the linked approval request and/or notification outbox row;
- `get_business_routing_integration` for the workflow result; and
- `apply_business_approval_decision` for atomic internal record transitions.

Migration 010 corrected category-specific linkage for high-risk and ambiguous
records. Migration 011 qualified the resolver's audit-event `RETURNING` columns
after the first native approval probe exposed a PostgreSQL ambiguity. All three
migrations are checksum-tracked and reproducible.

Approval decisions are applied atomically with the request transition:

- approved finance → `approved_for_internal_followup`;
- rejected support → `closed`;
- review human-review → `in_progress`;
- approved operations → `in_progress`;
- rejected operations → `cancelled`;
- approved sales → `qualified`; and
- spam decisions remain reversible (`released`, `quarantined`, or `review`).

The resolver preserves authorization, chat binding, expiry, replay protection,
and immutable audit events. It also records `resolved_status` in the original
outbox payload. Telegram message editing is not attempted because a safe native
edit operation and provider message context are not currently available; the
durable outbox status is the authoritative update.

## Native integrated execution evidence

### Incoming email → business record → outbox

Native Email Intake execution `287` used a pinned synthetic normalized email and
the real local classifier. It completed in about 7.05 seconds:

- persisted incoming email `59` with processing event `142`;
- local Ollama classification produced `sales`, `normal`, confidence `0.95`,
  classification result `33`, and processing event `143`;
- the published Business Router created sales lead `8` and routing attempt
  `27`;
- the transaction created notification outbox row `35` with
  `business_record_created`, `approval_required=false`, and a deterministic
  idempotency key.

The exact same synthetic email was replayed through native Email Intake
execution `291`. PostgreSQL returned `processing_status=duplicate`, the
classification claim returned `already_completed`, and the Business Router was
not called again. The existing business record and notification idempotency key
remained singular.

Native Router executions also covered sales, support, operations, spam, and
`other` policy branches. The corrected finance execution `273` created
`finance_request` record `3`, approval request `44`, and outbox row `33` in the
same transactional path.

### Mocked notification dispatch and retry

Notification Dispatch remained inactive and was tested with its Telegram send
node pinned to a synthetic provider response. Execution `276` claimed routine
sales notification `27`, exposed the redacted business reference/category/
priority/summary/required-action payload, and recorded synthetic provider ID
`930000001`.

Notification `28` was deliberately marked with a synthetic transport failure;
the database recorded `retryable_failure`, and native dispatch execution `285`
retried it successfully. PostgreSQL verified `status=sent`, `attempt_count=2`,
and the preserved failure history. No Telegram API call occurred.

### Native approval decisions

The published Approval Processing workflow was executed with a pinned
acknowledgement node, so its parser, resolver, audit, business-record update,
and event-envelope code ran natively without a provider call.

| Execution | Approval | Decision | PostgreSQL result |
|---|---:|---|---|
| 275 | 44 | approve | Finance request `3` → `approved_for_internal_followup`; audit event `74` |
| 277 | 42 | reject | Support ticket `5` → `closed` |
| 278 | 43 | review | Human-review record `4` → `in_progress` |
| 281 | 45 | expired callback | Approval → `expired`; no business decision |
| 282 | 41 | invalid token | Approval remained `pending`; immutable `invalid_token` audit |
| 283 | 41 | unauthorized user/chat | Approval remained `pending`; immutable `unauthorized` audit |
| 284 | 44 replay | replayed | No second decision; finance state unchanged |

Execution `275` returned the Phase 3C.7 envelope with `update_id=700000044`,
`processing_outcome=accepted`, `durability_status=durable`, and the approval
correlation identifier. Executions `281`–`283` likewise returned durable
envelopes for `expired`, `invalid_token`, and `unauthorized` outcomes.

The exact callback replay returned `resolution=replayed` and
`approval_event_id=NULL`; PostgreSQL confirmed approval `44` has one approved
decision and zero replay-created decisions.

Polling was not activated in Phase 3D. Offset advancement and parent-to-
subworkflow envelope preservation remain proven by the Phase 3C.7 native
execution recorded in commit `b54fd4f6d4562786c8fca98fd46e55990e4acd08`.

## Validation, migrations, and parity

- Native SDK validation passed for the Business Router, Notification Dispatch,
  Approval Processing, and Telegram Polling workflow sources.
- Native node configuration validation passed for all Router and Notification
  Dispatch nodes.
- Repository exports and native instance parity passed for affected Router and
  Notification Dispatch workflows: node counts, node names/types, connections,
  and changed parameters match.
- Published Business Router version:
  `c62120ff-8f0d-4e90-987e-1330e11cba80`.
- Notification Dispatch draft version:
  `1ed33372-de48-48ec-adff-11b575c22ca3`; it is unpublished/inactive.
- Migration reproducibility passed for fresh initialization, repeated
  execution, legacy upgrade, data preservation, and checksum verification
  through migration 011.
- Phase 3D rollback-only SQL regression passed for policy coverage,
  transactional record/outbox creation, duplicate idempotency, approval
  linkage/application, and notification retry.
- Previous Phase 3B and Phase 3C.5 regression suites passed. The Phase 3C.7
  envelope unit regression also passed.

## Controlled live Gmail-to-Telegram procedure

This is a future procedure only; it was not executed in Phase 3D.

1. Confirm the recipient policy is configured, Gmail Ingestion, Notification
   Dispatch, and Telegram Polling are inactive, and record the current polling
   offset and workflow versions.
2. Obtain explicit approval for one synthetic test message. Apply the existing
   `NEXUS_OPS_TEST` Gmail label and use a unique test message ID; do not search
   or retrieve unrelated mail.
3. Temporarily activate Gmail Ingestion only and verify one normalized email,
   one incoming-email row, and one classification result.
4. Confirm the expected category policy, business record, approval linkage,
   and exactly one pending outbox row. Stop if any count is greater than one.
5. Temporarily activate Notification Dispatch and verify one Telegram delivery
   to the configured private chat. Do not activate it before the outbox checks.
6. Record the polling offset, temporarily activate Telegram Polling, press one
   inline action once, then verify the approval state, business-record state,
   audit event, durable event envelope, callback telemetry, and persisted offset.
7. Immediately deactivate Gmail Ingestion, Notification Dispatch, and Telegram
   Polling. Verify no lease remains, no duplicate decision exists, and no
   unrelated records changed.

The live procedure requires an explicit user approval at the activation step.
Phase 3D stops before that step.

## Remaining limitations

- Fresh installations have no recipient identity until an operator configures
  `business_notification_recipient_policy`; the current instance was seeded
  from the previously authorized private chat. A missing recipient fails the
  transaction rather than creating an undeliverable outbox row.
- The original Telegram message is not edited after resolution; durable outbox
  payload status is updated instead.
- Gmail and Telegram transport behavior still require the future controlled
  live procedure. Synthetic native verification does not claim provider-level
  delivery or mailbox retrieval.
