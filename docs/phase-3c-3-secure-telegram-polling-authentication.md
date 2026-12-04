# Phase 3C.3 — Secure Telegram Polling Authentication

## Selected approach

Native n8n Telegram credential support is retained for the notification and
approval nodes. The installed n8n 2.49.8 `TelegramApi` credential is now named
`NEXUS OPS Telegram Bot` and stores an
encrypted `accessToken` and `baseUrl`, and its built-in credential test calls
`/bot<accessToken>/getMe`.

The installed HTTP Request node cannot reuse this credential safely. Its
predefined-auth path requires a credential `authenticate` handler, while the
Telegram credential has only its credential test and the Telegram node builds
the bot URL itself. The HTTP Request type definition also exposes only generic
credential references.

NEXUS OPS therefore uses the minimal private custom node:

`CUSTOM.nexusOpsTelegramPolling`

It reads `telegramApi` through n8n's encrypted credential API at execution
time. The token is used only to construct the in-memory request URL. The node
supports only read-only operations:

- `getMe`
- `getWebhookInfo`
- `getUpdates`

It returns only allowlisted Telegram response fields and replaces transport
errors with a token-free error shape. The old environment-token URL and
`NEXUS_OPS_TELEGRAM_BOT_TOKEN` Compose variable were removed.

## Security controls

- No token is present in workflow parameters, expressions, exports, `.env`, or
  repository files.
- The adapter requires HTTPS and the Telegram API hostname.
- No send, delete, edit, webhook, or other mutating operation is implemented.
- Provider error objects are not rethrown because they may contain request
  metadata; execution output never contains the request URL.
- No credential data was extracted from PostgreSQL or n8n's credential store.
- No global n8n security setting was changed.
- No public endpoint or tunnel was added.

## Validation

- n8n 2.49.8 loaded `CUSTOM.nexusOpsTelegramPolling` successfully.
- Native MCP discovered the custom node with all three read-only operations.
- Synthetic adapter test passed with a sentinel token: credential use occurred
  in memory, polling parameters were shaped correctly, and the sentinel did
  not appear in output.
- Native MCP node validation passed for all three workflows:
  - Polling: 10/10 nodes
  - Notification Dispatch: 4/4 nodes
  - Approval Processing: 5/5 nodes
- All workflows remain inactive.
- PostgreSQL, n8n, and Ollama remain healthy.

## Controlled connectivity test

The temporary manual-only probe used the renamed **NEXUS OPS Telegram Bot**
credential and was archived after testing:

- Execution `99`: `getMe` succeeded; username was `NexusOpsAutomationBot`.
- Execution `100`: `getWebhookInfo` succeeded; `url` was empty and one update
  was pending.
- Execution `101`: `getUpdates` used offset `0`, limit `1`, timeout `0`, and
  `allowed_updates=["message"]`; it returned the controlled `/start` update.
- Execution `102`: `getWebhookInfo` still reported one pending update, proving
  the update was not acknowledged or discarded.

The numeric user and chat IDs were reported in the controlled handoff and are
intentionally not committed to repository documentation before authorization.
No authorization, notification, scheduled execution, or Gmail activity was
performed.

Execution data contained only the safe Telegram response fields. No bot token,
credential field, or bot URL appeared in node output or recent n8n logs.
