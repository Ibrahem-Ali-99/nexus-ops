# Phase 2.5B — Gmail Integration

Status: Gmail API connectivity and exact label resolution verified; workflow remains inactive pending explicit approval.

## Native MCP implementation

The native `nexus_ops` MCP server found the existing credential named `NEXUS OPS Gmail OAuth2` with type `gmailOAuth2`. The credential was attached to the `Gmail Trigger` node in `NEXUS OPS | Gmail Ingestion` (`8Slynt5QWZyRplji`). No OAuth token, client secret, or credential value was read or committed.

The updated adapter graph is:

```text
Gmail Trigger
  -> Normalize Gmail Message Adapter
  -> Run Normalized Email Intake
  -> Format Gmail Ingestion Outcome
```

The existing intake subworkflow continues through normalization and validation, PostgreSQL persistence, local classification, and the existing internal business router. All four workflows remain inactive and unpublished.

## Safety configuration

- Poll interval: every 5 minutes.
- Maximum batch size: 10 messages.
- Exact Gmail label filter: `NEXUS_OPS_TEST` -> `Label_8285720738234938675`.
- Gmail query boundary: `-label:NEXUS_OPS_HANDLED -in:spam -in:trash`.
- Spam, trash, and drafts are excluded.
- Attachment contents remain disabled; only attachment metadata is retained.
- No send, delete, archive, mark-read, or label-modification operation is present.
- The workflow is inactive and has no published active version.

The trigger uses the exact ID in `filters.labelIds` before retrieving message contents. If label resolution fails in a future deployment, the workflow must stay inactive; no guessed ID or broadened query is acceptable.

## Label and OAuth verification

The native Gmail label lookup was retried through the Gmail Trigger node's supported `getLabels` load-options method using the discovered credential. Google no longer returned HTTP 403, confirming that the API is reachable. The fresh unfiltered result returned:

```text
NEXUS_OPS_TEST -> Label_8285720738234938675
```

The exact ID was applied to `filters.labelIds`. The n8n credential inventory confirms the credential metadata and n8n-side permissions; it does not expose OAuth access tokens or the granted Google scope set. Successful read-only label enumeration verifies connectivity, but does not prove the exact Google scope set.

Required manual action:

1. Keep the workflow inactive until explicit approval for a controlled live test.
2. Before activation, confirm the label still resolves to `Label_8285720738234938675`.
3. Reconnect the credential if Google OAuth Testing-mode expiry or grant revocation requires it.

## Google OAuth Testing-mode limitation

For an External Google OAuth consent screen left in Testing mode, refresh credentials can expire after the testing window and Google may require the user to reconnect the n8n credential. Reconnection is also required after changing scopes or when Google revokes the grant. The workflow must remain read-only and limited to `https://www.googleapis.com/auth/gmail.readonly`; do not add modify, send, or full-mailbox scopes for this phase.

References:

- [n8n Google OAuth2 single-service credential](https://docs.n8n.io/integrations/builtin/credentials/google/oauth-single-service/)
- [n8n Gmail Trigger](https://docs.n8n.io/integrations/builtin/trigger-nodes/n8n-nodes-base.gmailtrigger/)
- [Google Gmail API scopes](https://developers.google.com/workspace/gmail/api/auth/scopes)
- [Google OAuth web-server flow](https://developers.google.com/identity/protocols/oauth2/web-server)

## Verification performed

- Native workflow inventory: four NEXUS OPS workflows found; all inactive.
- Native credential discovery: exact named Gmail OAuth2 credential found.
- Credential binding: applied to the Gmail Trigger.
- Native Gmail label enumeration: connectivity succeeded; `NEXUS_OPS_TEST` resolved to `Label_8285720738234938675`.
- Exact label filter: applied to `filters.labelIds`.
- Native node validation: all four executable Gmail adapter nodes valid.
- Native pinned synthetic adapter regressions: five cases passed (plain text, HTML-only, multipart, empty subject, and invalid-provider normalization).
- No live Gmail trigger, unrelated mailbox read, attachment download, email mutation, workflow activation, or publication was performed.

The pinned adapter regressions intentionally bypassed the intake subworkflow with synthetic output so they did not create database test rows. They verify provider normalization and the output contract, not live Gmail polling or end-to-end persistence.

## Export

The native snapshot is exported at:

`workflows/nexus-ops-gmail-ingestion-phase-2.5b.json`

