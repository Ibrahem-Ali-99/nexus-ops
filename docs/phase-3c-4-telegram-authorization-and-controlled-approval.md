# Phase 3C.4 — Telegram Authorization and Controlled Approval

## Scope

The confirmed Telegram identity was registered through the existing approval
authorization fields. The controlled request is synthetic only; no Gmail,
business, payment, email, or irreversible action is connected to it.

The database record stores the approved numeric user ID and private chat ID in
the approval request, with a pending state and an expiration timestamp. The
authorization is persistent and the notification outbox key is idempotent.

## Security fixes applied

- Migration 005 adds a Telegram-specific resolver that requires the authorized
  user ID and the expected private chat ID to match.
- Migration 006 adds a separate exact 128-bit opaque callback token. It is used
  only in compact Telegram callback data and is never treated as a prefix.
- Migration 007 gives legacy approval producers a PostgreSQL-generated callback
  token default.
- Approval expiration, terminal-state, replay-key and atomic row-lock checks
  remain enforced in PostgreSQL.
- Notification dispatch remains separate from callback polling and is inactive
  after the single controlled delivery.

## Controlled delivery result

- Approval request: `21`
- Notification outbox row: `13`
- Delivery workflow execution: `114`
- Telegram message ID: `2`
- Delivery status: `sent`
- Approval state after delivery: `pending` at delivery time.

The authorized Telegram user then pressed **Approve** exactly once. The
callback was accepted by the PostgreSQL resolver in approval execution `171`
and polling execution `169`:

- Result: `accepted`
- Resulting state: `approved`
- Approval audit event: `42`
- Decision time: `2026-11-29 00:04:30 Africa/Cairo`

Subsequent callback deliveries returned `replayed` with no new approval event.
No business router, payment, email, or irreversible action was invoked.

An earlier automatic attempt failed with Telegram `BUTTON_DATA_INVALID` because
the original callback representation exceeded Telegram's 64-byte limit. No
message was delivered by that attempt. The compact exact callback-token design
was then validated and the single controlled notification was delivered
successfully.

## Current workflow state

- Telegram Approval Processing: active and published for callback handling.
- Telegram Update Polling: deactivated after the controlled decision.
- Telegram Notification Dispatch: inactive after the single delivery.
- Gmail Ingestion: inactive.
- No ATLAS workflow or service was modified.

At deactivation, the durable polling offset remained `0`. A later poll also
reported an offset-advance `NaN` input error, so the poller was stopped rather
than forcing offset advancement. The approval state and replay protection were
correct despite that polling cleanup issue.

## Manual action

Open the private Telegram chat with `NexusOpsAutomationBot` and press exactly
one button in the delivered NEXUS OPS message:

- **Approve** — records an approved state.
- **Reject** — records a rejected state.
- **Review** — records a review state.

Do not send a text command and do not press more than one button. The polling
workflow should receive the callback within its next 30-second interval. The
decision is still subject to the authorized user/chat, exact callback token,
expiration and replay protections.
