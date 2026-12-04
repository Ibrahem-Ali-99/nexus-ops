# Phase 2.5A — Real Email Provider Integration Preparation

Status: prepared and verified with synthetic Gmail payloads only. The Gmail workflow remains inactive and unpublished. No real Gmail account, OAuth token, or mailbox was connected.

## Architecture

`NEXUS OPS | Gmail Ingestion` (`8Slynt5QWZyRplji`) is a separate provider adapter:

```text
Gmail Trigger (dormant, 5-minute poll, label query)
  -> Normalize Gmail Message Adapter
  -> Run Normalized Email Intake
  -> Format Gmail Ingestion Outcome
```

The adapter calls `NEXUS OPS | Email Intake` (`I724WXSqjLtgj8KI`) through a new dormant `Execute Workflow Trigger` named `Receive Normalized Email`. The existing Manual Trigger -> Generate Sample Email path is unchanged. Both paths therefore share Phase 2.1 validation, Phase 2.2 persistence/idempotency, Phase 2.3B classification, and Phase 2.4 business routing.

The Gmail trigger is configured for:

- `messageReceived`, parsed output (`simple=false`), maximum 10 messages per poll.
- Every 5 minutes.
- Gmail query: `label:NEXUS_OPS_TEST -label:NEXUS_OPS_HANDLED -in:spam -in:trash`.
- `includeSpamTrash=false`, `includeDrafts=false`.
- `downloadAttachments=false`.
- No Gmail node is used to send, delete, archive, mark read, or apply labels.

The `NEXUS_OPS_HANDLED` exclusion is a future boundary only; this phase never applies that label. Reprocessing is safe because the existing database function enforces the unique `(source, message_id)` boundary. Gmail's stable API message ID is used as both `provider_message_id` and the normalized `message_id`, with `source=gmail`.

## Provider-independent adapter contract

The shared intake entry point accepts:

| Field | Type | Contract |
|---|---|---|
| `message_id` | string | Stable provider message ID; Gmail API `id` for this adapter |
| `sender` | string | Address extracted from parsed `From`, normalized by Phase 2.1 |
| `subject` | string | Trimmed; empty is allowed when body is present |
| `body` | string | Plain text preferred; HTML-only messages receive deterministic tag-stripped text |
| `received_at` | string | ISO-8601 timestamp; Phase 2.1 canonicalizes to UTC |
| `has_attachments` | boolean | Metadata-only flag; contents are not downloaded |
| `source` | string | `gmail` |

The adapter also emits `thread_id`, `body_format`, `attachment_metadata`, `attachment_contents_downloaded=false`, `source_mutation=none`, and `adapter_contract=nexus_ops.email.v1` for observability. These fields are not passed into the business intake function and do not bypass validation.

Mapping behavior:

- Plain text is preferred over HTML.
- HTML-only messages are reduced to readable text after removing script/style blocks and tags and decoding common entities.
- Missing subjects become `""`; a missing subject is accepted when the body is non-empty.
- Multipart structures are inspected only for attachment names/IDs. Binary contents are never downloaded or forwarded.
- Invalid or missing provider fields are left for the existing Phase 2.1 validator to reject with its explicit error codes.

## OAuth preparation (manual boundary)

The authenticated n8n instance currently has no Gmail OAuth credential. The workflow was therefore saved without a credential assignment; no unsupported credential creation was attempted.

For the local deployment at `http://localhost:5679`, create the credential manually only when ready to connect a designated test mailbox:

1. In Google Cloud Console, create or select a dedicated project for NEXUS OPS.
2. Enable only the Gmail API.
3. Configure the OAuth consent screen. Use **Internal** for a Workspace-only test, or **External** and add the designated mailbox as a test user for a personal/external account. Keep the app in Testing while preparing it.
4. Add the minimum read-only scope: `https://www.googleapis.com/auth/gmail.readonly`. Do not grant `gmail.modify`, `gmail.send`, `https://mail.google.com/`, or settings scopes in Phase 2.5A.
5. Create an OAuth client ID of type **Web application**.
6. Add this exact Authorized redirect URI:

   `http://localhost:5679/rest/oauth2-credential/callback`

   Copy the OAuth Redirect URL displayed in the n8n credential panel and compare it character-for-character before saving. The host port is 5679 because Docker maps host `5679` to n8n's internal port 5678.
7. In n8n, create a credential of type **Gmail OAuth2 API** named `NEXUS OPS Gmail OAuth2`, enter the Google Client ID and Client Secret, select **Connect my account**, and save it. Never place either secret or any access/refresh token in this repository.
8. Create the Gmail label `NEXUS_OPS_TEST` manually and apply it only to designated test messages. Do not activate this workflow in Phase 2.5A.

n8n's self-hosted Google OAuth documentation requires a custom OAuth client and says to copy the redirect URL from the credential panel. It also notes that an External app in Testing has consent/token expiry after seven days, so a test credential may need reconnection. Gmail's official scope guidance identifies `gmail.readonly` as restricted read access and recommends choosing the narrowest possible scope. Sources: [n8n Google OAuth2 single service](https://docs.n8n.io/integrations/builtin/credentials/google/oauth-single-service/), [n8n Gmail Trigger](https://docs.n8n.io/integrations/builtin/trigger-nodes/n8n-nodes-base.gmailtrigger/), [Google Gmail API scopes](https://developers.google.com/workspace/gmail/api/auth/scopes), and [Google OAuth web-server flow](https://developers.google.com/identity/protocols/oauth2/web-server).

No paid API or subscription is required by this design. Gmail API quotas and Google's OAuth verification/testing rules still apply. The workflow uses no external API beyond the future Gmail OAuth connection.

## Native n8n capability findings

- `n8n-nodes-base.gmailTrigger` is available at v1.4 and supports message-received polling, Gmail search syntax, parsed message output, and a `downloadAttachments` option that is disabled here.
- `n8n-nodes-base.gmail` is available for later message operations, but no Gmail action node is used in this phase because the safety boundary is read-only.
- The existing PostgreSQL credential and functions remain unchanged.
- n8n MCP cannot directly execute a live Gmail Trigger; its native test harness can pin trigger output and bypass the external provider. This was used for all verification below.

## Verification

All tests used native n8n MCP `test_workflow` with pinned synthetic `Gmail Trigger` output. No real mailbox was read.

| Test | Expected | Observed |
|---|---|---|
| Plain text, mixed-case sender and whitespace | Normalize address/text, accept | Passed; `sales@example.com`, UTC timestamp, `accepted` and sales route |
| HTML-only, empty subject, attachment metadata | Text fallback, empty subject allowed, metadata only | Passed; body fallback, subject `""`, `invoice.pdf`, `attachment_contents_downloaded=false`, accepted |
| Multipart plain+HTML with attachment | Prefer plain text, flag attachment | Passed; plain text selected, `screenshot.png`, accepted |
| Missing subject with non-empty body | Empty subject accepted | Passed; subject `""`, accepted and operations route |
| Replay of the same Gmail message ID | Source/message idempotency | Passed; explicit `duplicate`, no new classification or business action |
| Invalid sender and timestamp | Preserve Phase 2.1 rejection codes | Passed; `rejected` with `INVALID_SENDER_EMAIL` and `INVALID_TIMESTAMP`, persisted to rejected-input logging |
| Existing Manual Trigger synthetic path | Phase 2.1–2.4 regression | Passed; synthetic generator and validation remained intact; full path returned accepted |
| Database cleanup | No synthetic test residue | Passed; removed 4 temporary Gmail incoming rows and 17 Gmail processing events, then removed the invalid Gmail rejected row/event and 1 synthetic `msg-0001` row plus its 4 events; verification counts were zero |

The end-to-end pinned Gmail tests also verified actual downstream outputs: validation status, PostgreSQL persistence status, classification status, model metadata, and Phase 2.4 internal routing status. The workflow and parent workflow both remain inactive and unpublished.

## Limitations and Phase 2.5B boundary

- A Gmail OAuth credential and designated test mailbox still require manual setup; no live provider test was performed.
- n8n's MCP test harness cannot prove Gmail's live polling behavior, label search semantics, or OAuth consent behavior.
- Gmail polling is at-least-once. The database idempotency boundary protects against duplicate and concurrent delivery, but the workflow does not yet apply a handled label or maintain a provider-side cursor.
- HTML conversion is intentionally conservative and does not implement a full MIME/HTML rendering engine. Complex MIME variants should be tested in Phase 2.5B.
- Attachment contents are explicitly out of scope.
- OAuth app verification, Workspace policy, quotas, and seven-day Testing-mode token expiry are external Google constraints.
