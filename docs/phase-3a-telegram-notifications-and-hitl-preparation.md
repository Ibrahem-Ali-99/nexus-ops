# Phase 3A: Telegram notifications and human-in-the-loop preparation

Status: superseded implementation preparation. The architecture in this
document remains authoritative; the inactive Phase 3B workflows and applied
migration are documented in
[`phase-3b-telegram-notifications-and-approval-engine.md`](phase-3b-telegram-notifications-and-approval-engine.md).
No Telegram bot, live credential, Telegram connectivity, or public endpoint was
created. Gmail Ingestion remains inactive. ATLAS was not touched.

## Native n8n capability findings

The installed NEXUS OPS n8n instance exposes these native Telegram capabilities:

- Telegram node v1.2 with chat, callback, file, and message resources.
- `sendMessage` with text, parse mode, and inline-keyboard reply markup.
- `answerQuery` for acknowledging callback queries.
- `sendAndWait` with approval, free-text, and custom-form response modes.
- Telegram Trigger v1.5 with `message` and `callback_query` events, plus
  `chatIds` and `userIds` restrictions.

`sendAndWait` chat approval is not the Phase 3A foundation: its native chat
approval path requires the n8n instance to be reachable over public HTTPS. The
local deployment is intentionally bound to `127.0.0.1:5679`.

## Inbound transport decision

The installed Telegram Trigger is webhook-based. Its lifecycle calls Telegram
`setWebhook` when a workflow is enabled and removes the webhook when disabled;
there is no long-polling mode or polling parameter in the installed node
definition. The official n8n source confirms this behavior in the
[Telegram Trigger implementation](https://github.com/n8n-io/n8n/blob/master/packages/nodes-base/nodes/Telegram/TelegramTrigger.node.ts).

Therefore, local n8n cannot receive Telegram callbacks while it remains
localhost-only. Telegram long polling is not a native compatibility option for
this installed n8n node. A separate long-poll adapter could be designed later,
but it would be an additional service and is deliberately outside Phase 3A.
Do not point Telegram at `localhost` and do not enable a Telegram Trigger until
an approved inbound transport exists. n8n's [Telegram Trigger documentation](https://github.com/n8n-io/n8n-docs/blob/main/docs/integrations/builtin/trigger-nodes/n8n-nodes-base.telegramtrigger/README.md)
also documents the trigger's event model and webhook behavior.

Outbound notifications can be prepared independently because n8n can call the
Telegram send operation without exposing n8n inbound. Approval processing must
remain a separate workflow and must not be coupled to Gmail ingestion.

## Recommended workflow architecture

```text
Business Router / future business workflows
        |
        | minimal event envelope
        v
NEXUS OPS | Business Notifications
        |
        v
PostgreSQL transactional outbox  -->  Telegram sendMessage
        ^                                  |
        |                                  | inline callback: opaque approval token
        |                                  v
        +-- NEXUS OPS | Approval Intake <-- Telegram Trigger (future transport)
                    |
                    +-- atomic approval decision and audit event
```

### Business Notifications

Create a reusable subworkflow invoked by `Execute Workflow` from business
routers. Its input is an allowlisted envelope, not an email object:

`event_id`, `action_id`, `notification_type`, `severity`, a short safe summary,
`approval_id` when applicable, and `expires_at`.

The workflow writes an outbox row and returns an idempotent enqueue result. A
separate dispatcher claims pending rows, renders a short notification, sends
it with the native Telegram node, and records the provider message ID. The
notification must never include full email contents, attachments, raw headers,
personal addresses, or untrusted HTML.

### Approval Intake

Approval processing is a separate workflow. The preferred future path is a
Telegram Trigger restricted by both Telegram `userIds` and `chatIds`, receiving
only callback queries. Callback data should contain an opaque approval token
and decision (`approve`, `reject`, or `review`), not business data.

The workflow must validate, in order:

1. callback shape and token format;
2. authorized numeric Telegram user ID and expected chat ID;
3. token lookup and expiration using database time;
4. pending state;
5. atomic compare-and-set from `pending` to `approved`, `rejected`, or `review`;
6. unique replay key and immutable audit event.

Unauthorized, expired, terminal, malformed, and replayed actions fail closed and
receive only a generic response. No approval action may send email, mutate
Gmail, or bypass the existing business persistence functions.

### Approval state machine

`pending -> approved | rejected | review | expired`

The terminal states are immutable. Expiration is enforced in the database, not
only by a visual Telegram countdown. Authorized user IDs are stored as a
numeric allowlist; display names and usernames are not authorization factors.

## Required database migration

`database/migrations/004_nexus_ops_phase_3a_telegram.sql` adds three durable
primitives without changing existing Phase 2 tables:

- `nexus_ops.approval_requests`: hashed opaque token, business reference,
  authorized user IDs, expected chat ID, state, expiration, and decision actor.
- `nexus_ops.approval_events`: append-only audit records with a unique replay
  key per approval.
- `nexus_ops.notification_outbox`: minimal payload, recipient, idempotency key,
  delivery state, lease, attempts, and provider message ID.

The migration also includes small database helpers for atomic approval
resolution, outbox claiming with `FOR UPDATE SKIP LOCKED`, and idempotent
delivery completion. The migration was reviewed and applied for Phase 3B.
Migration lifecycle tracking and the legacy baseline path are documented in
`docs/phase-3c-1-database-migration-reproducibility.md`.

The business action and its outbox row must be inserted in one database
transaction. Dispatcher retries use a lease and bounded attempts. A unique
idempotency key prevents duplicate notification rows; the approval row lock and
unique replay key prevent duplicate decisions.

## Security controls

- Keep the Telegram bot token only in the n8n credential store or a protected
  local secret, never in Git, workflow exports, logs, or notification payloads.
- Store only token hashes in PostgreSQL. Use short-lived opaque callback tokens.
- Allow only explicitly approved numeric Telegram user IDs and chat IDs.
- Use generic unauthorized/expired/replayed responses.
- Include identifiers, status, severity, and a redacted summary only; never
  email bodies, attachments, raw addresses, or sensitive fields.
- Keep `Gmail Ingestion` inactive until a separately approved test.
- Do not expose n8n publicly in the current deployment. If a webhook transport
  is later approved, require HTTPS, an allowlisted route, secret-token
  verification, and a separate bot for testing.
- Keep notification delivery, approval intake, and email ingestion as separate
  workflows with explicit contracts and no shared trigger.

## Exact manual bot setup for a later phase

1. In Telegram, open `@BotFather`, create a dedicated non-production bot, and
   store the generated token in a password manager. Do not paste it into Git,
   this repository, or a public issue.
2. Keep the bot in a private operator chat or dedicated restricted group. Do
   not add it to broad business groups during testing.
3. Establish the approved operator numeric Telegram user IDs and the expected
   chat ID through a controlled test. Record only those numeric IDs in the
   protected configuration/allowlist.
4. Choose the inbound transport before creating the n8n credential: approved
   public HTTPS webhook infrastructure, or a separately reviewed long-poll
   adapter. Do not configure a Telegram webhook to the local `localhost:5679`
   address; the native trigger cannot receive it.
5. Create the n8n Telegram API credential manually only after the transport
   decision. Set both Telegram Trigger `userIds` and `chatIds` restrictions.
6. Use inline callback buttons for approve/reject/review. Keep callback data
   opaque and short; do not put email data in it.
7. Test with one synthetic approval, then test unauthorized, expired, replayed,
   and duplicate-delivery cases. Only after those pass should a production bot
   or real business action be considered.

## Current blockers and next implementation sequence

1. Approve an inbound transport compatible with the localhost-only security
   boundary; native long polling is unavailable in the installed node.
2. Review and apply migration 004 through the normal migration runner.
3. Create the non-production bot and credential manually.
4. Implement and validate the notification subworkflow, then the approval
   intake workflow, with inactive workflows until controlled approval.
5. Run synthetic outbox and approval tests before any Telegram connectivity.

No Telegram connectivity was implemented in Phase 3A.
