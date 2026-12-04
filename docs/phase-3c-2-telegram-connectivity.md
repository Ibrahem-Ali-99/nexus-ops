# Phase 3C.2 — Telegram Connectivity

## Current status

The existing n8n Telegram credential was discovered through native MCP as:

- Name: `NEXUS OPS Telegram Bot`
- Type: `telegramApi`
- Accessible through the NEXUS OPS n8n project

The credential is now attached to the native Telegram nodes:

- `NEXUS OPS | Telegram Notification Dispatch` → `Send Minimal Telegram Notification`
- `NEXUS OPS | Telegram Approval Processing` → `Acknowledge Telegram Callback`

Both workflows remain inactive. No notification was sent and no approval was
authorized.

## Polling credential investigation

The installed n8n HTTP Request node is v4.5. Its native credential contract
exposes generic HTTP credential types for predefined requests, but does not
expose `telegramApi` as a reusable HTTP Request credential reference. The
Telegram API credential is implemented for the native Telegram node family;
the polling node previously referenced the pre-existing
`NEXUS_OPS_TELEGRAM_BOT_TOKEN` environment path.

No new token was added to `.env`, no token was copied into another credential,
and no workaround was used. Native MCP rejected both a temporary legacy-token
workflow edit and a manual execution because they would bypass the requested
encrypted-credential boundary and could mutate polling state.

Phase 3C.3 implements the minimal private adapter path (see
[`phase-3c-3-secure-telegram-polling-authentication.md`](phase-3c-3-secure-telegram-polling-authentication.md)). The adapter reads the
existing encrypted `telegramApi` credential at runtime, constructs the
`https://api.telegram.org/bot<token>/...` URL only in memory, allows only
read-only `getMe`, `getWebhookInfo`, and `getUpdates` operations, and strips
request metadata from its output. Provider errors are normalized so a bot URL
cannot appear in execution output.

## Validation

Native n8n MCP node validation passed for all nodes in all three workflows:

- Update Polling: 10/10 nodes
- Notification Dispatch: 4/4 nodes
- Approval Processing: 5/5 nodes

Credential binding updates returned no validation warnings. All three
workflows remain inactive. The workflow graphs contain schedule/execute-
workflow triggers only; no public webhook trigger was added.

## Connectivity results

Phase 3C.3 completed controlled read-only `getMe`, `getWebhookInfo`, and
`/start` retrieval using the private adapter. The bot identity and webhook
status were verified, and the pending update remained unacknowledged. Numeric
user/chat IDs were reported for explicit authorization and were not authorized
automatically. No unrelated messages were read.

## Manual credential configuration

1. In n8n, open the existing **NEXUS OPS Telegram Bot** credential and keep the
   access token only in the encrypted credential fields.
2. Keep **Base URL** set to `https://api.telegram.org`.
3. Do not add `NEXUS_OPS_TELEGRAM_BOT_TOKEN` to `.env`, Compose, workflow
   parameters, or exports. The private adapter reads the encrypted credential
   directly at execution time.
4. Restart only the NEXUS OPS n8n service after installing or updating the
   adapter mount:

   ```powershell
   docker compose --env-file .env restart n8n
   ```

5. Before any activation, perform read-only `getMe` and `getWebhookInfo`
   checks, then retrieve only the pending controlled `/start` update. Report
   the numeric user and chat IDs for explicit confirmation; do not authorize
   them automatically.

The polling, notification, and approval workflows must remain inactive until
those checks and authorization are separately approved.
