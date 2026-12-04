# Phase 3B: Telegram notifications and approval engine

Status: implemented as inactive, unbound n8n drafts. No Telegram bot was
created or connected, no Telegram update was retrieved, and no new scheduled
workflow is active. Gmail Ingestion remains inactive and ATLAS was not touched.

## Implemented artifacts

| Artifact | Native ID | Status | Purpose |
| --- | --- | --- | --- |
| NEXUS OPS \| Telegram Approval Processing | `YXWPCtTCxg4HuJe1` | inactive draft | Parse callback queries, validate token/user/chat, resolve one decision atomically, and acknowledge the callback. |
| NEXUS OPS \| Telegram Notification Dispatch | `ewD5oN27OCwcmPAv` | inactive draft | Claim one outbox row, send a minimal notification with optional inline buttons, and record the provider message ID. |
| NEXUS OPS \| Telegram Update Polling | `Pk4eQueT4LwS4ce7` | inactive draft | Poll `getUpdates`, enforce one consumer, delegate updates, and advance the offset only after handling. |

All three graphs passed native n8n MCP validation. Only the existing
`NEXUS OPS PostgreSQL` credential was present in the original drafts; the
Telegram credential was bound during Phase 3C.2.

Phase 3C.2 attached the discovered encrypted `telegramApi` credential to the
native notification and callback nodes. Polling connectivity remains blocked
pending a safe encrypted-credential strategy for the HTTP Request `getUpdates`
call; see [`phase-3c-2-telegram-connectivity.md`](phase-3c-2-telegram-connectivity.md).

## Database migration

Migration 004 was reviewed and is now tracked by the repository migration
runner. Existing pre-tracking databases are structurally baselined, so
historical migrations are not replayed against newer rows. The migration
reproducibility fix is documented in
`docs/phase-3c-1-database-migration-reproducibility.md`.

It provides:

- `approval_requests` with persistent state, token binding, numeric authorized
  user IDs, expected chat ID, expiry, and decision actor;
- `approval_events` with immutable replay keys and security outcomes;
- `notification_outbox` with unique idempotency keys, leases, attempts,
  provider message IDs, retry scheduling, and dead-letter state;
- `telegram_polling_state` with durable offset and single-consumer lease;
- enqueue, claim, failure, delivery, approval-resolution, offset-advance, and
  lease-release functions.

The approval resolver requires the callback token hash, authorized user ID,
and pending/unexpired state. The database row lock and unique replay key make
concurrent decisions resolve to one terminal decision.

## Polling and delivery behavior

The polling workflow runs every 30 seconds but remains inactive. It claims a
45-second PostgreSQL lease, calls Telegram `getUpdates` with the persisted
offset and `allowed_updates=["callback_query"]`, and invokes the approval
subworkflow once per update. The offset advances only after the subworkflow
returns successfully. Empty or failed polls release the lease without
advancing the offset.

The notification workflow runs every 30 seconds when later activated. It uses a
120-second outbox lease, native Telegram retries (three attempts with a
five-second delay), and bounded database retry/dead-letter handling. The
current delivery model is at-least-once: a process crash after Telegram accepts
a message but before PostgreSQL records the provider message ID can result in
one duplicate notification after lease expiry. Approval callbacks remain safe
because token, authorization, expiry, terminal-state, and replay checks are
database-enforced.

Telegram rate-limit responses during polling release the lease and retry on the
next scheduled run. Notification delivery failures retain the claimed row
until lease expiry, after which it is retried; attempts are bounded and rows
eventually become `dead`.

Messages contain only a short allowlisted summary, severity, notification type,
and expiry metadata. They do not include email bodies, attachments, raw
addresses, credentials, or sensitive fields. Approval processing records a
decision only; it does not trigger payments, external email, Gmail mutation, or
other irreversible actions.

## Synthetic verification

Run:

```powershell
.\scripts\verify-phase-3b-telegram.ps1
```

The test uses only synthetic Telegram JSON fixtures and a transaction that is
rolled back. Verified cases:

- successful approve and reject decisions;
- unauthorized user rejection;
- invalid token rejection;
- expired approval closure;
- duplicate callback replay rejection;
- terminal-state protection after the first decision;
- transactional outbox enqueue idempotency;
- notification claim and retryable failure recording;
- single-consumer polling lease protection;
- offset advancement and recovery;
- lease release and restart-safe durable state primitives.

No live Telegram API request was made.

## Manual setup for a later controlled test

Do not perform these steps until live Telegram connectivity is explicitly
approved.

### BotFather

1. Open Telegram and start a chat with `@BotFather`.
2. Run `/newbot`, choose a non-production display name, then choose a unique
   username ending in `bot`.
3. Store the returned bot token in a password manager. Never commit it, place
   it in a workflow export, or paste it into an issue or chat.
4. Keep the bot in one private operator chat or a dedicated restricted group.
5. Because polling is used, ensure the bot has no active webhook. Once the
   token is configured, use a controlled `deleteWebhook` request with
   `drop_pending_updates=false`; do not discard pending updates during setup.

### n8n credential and polling secret

1. In n8n, open **Credentials → New → Telegram API**.
2. Name it exactly `NEXUS OPS Telegram Bot` and paste the BotFather token.
3. Attach that credential to `Send Minimal Telegram Notification` and
   `Acknowledge Telegram Callback`.
4. Do not duplicate the token into `.env` for polling. Phase 3C.2 confirmed
   that the installed HTTP Request node cannot safely reuse the encrypted
   `telegramApi` credential for Telegram's bot-token path. Resolve that
   credential boundary before any polling test.
5. Recreate only the NEXUS OPS n8n container after the secret is set. Do not
   change any ATLAS service.
6. Determine the approved numeric Telegram user ID and chat ID from the
   controlled private chat. Put those IDs into each approval request's
   `authorized_user_ids` and `expected_chat_id`; usernames and display names
   are not authorization factors.

### Safe activation order later

1. Review the exact token, user-ID, chat-ID, expiry, and minimal payload values.
2. Publish/activate Approval Processing first.
3. Publish/activate Notification Dispatch second.
4. Activate Telegram Update Polling last.
5. Send one synthetic approval request, verify approve/reject/review,
   unauthorized, expiry, replay, rate-limit, and restart behavior, then stop
   all three workflows until production approval is granted.

The workflows are intentionally inactive now. This phase stops before live
Telegram connectivity.
