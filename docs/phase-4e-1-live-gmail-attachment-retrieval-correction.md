# Phase 4E.1 — Live Gmail Attachment Retrieval and Business Routing Correction

## Status

Implemented and natively verified. Live Gmail recovery for incoming email `76` was deliberately not executed. Gmail Ingestion, Notification Dispatch and Telegram Update Polling remain inactive; the selective retrieval workflow is a callable subworkflow with no production trigger of its own.

## Confirmed root cause

The Phase 4E demonstration executions proved that OAuth and the exact `NEXUS_OPS_TEST` label filter were working, but the Gmail Trigger was configured with `downloadAttachments=false` and did not provide a complete MIME payload. The adapter converted that incomplete input into `has_attachments=false`. The selective retrieval subworkflow then received `{}` as its live message metadata and stopped after the label gate. It had no native Gmail API request node, so it could not call `users.messages.get` to discover MIME parts or `users.messages.attachments.get` to retrieve bytes.

- Execution 931: Gmail polling, OAuth, label detection and normal email persistence/classification succeeded; attachment metadata was incorrectly represented as `has_attachments=false`.
- Execution 938: selective retrieval accepted the exact label but executed only the receive/normalize/label nodes; no attachment bytes or intake record were produced.
- Execution 944: the already-routed generic operations notification was sent (`operations_task#5`, notification `67`), confirming routing occurred before attachment discovery.

## Corrections

1. `NEXUS OPS | Gmail Selective Attachment Retrieval` now has authenticated HTTP Request nodes for:
   - `users.messages.get?format=full`
   - `users.messages.attachments.get`

   Both use the existing encrypted `NEXUS OPS Gmail OAuth2` credential, exact-label gating remains upstream, `downloadAttachments=false` is unchanged, and no token is logged or stored.

2. Nested MIME traversal, declared-size limits, base64url decoding and `%PDF-` signature validation remain bounded. Missing provider metadata and sanitized provider-error envelopes produce `retrieval_failed`; a real Gmail payload with no eligible PDF produces `metadata_inspected`. The workflow never substitutes an attachment ID or zero value.

3. Retrieval outcomes converge into an explicit event envelope containing `gmail_message_id`, `provider_attachment_id`, `correlation_id`, `processing_outcome` and `durability_status`. This prevents the parent from losing the accepted/rejected attachment result at a subworkflow branch boundary.

4. Gmail Ingestion now waits for attachment discovery before business routing. Invoice attachment outcomes use the attachment-first path and persist only the email correlation, avoiding an unrelated generic operations record. Confirmed attachment-free or non-invoice mail retains the existing normalized email intake and business router. Discovery failures remain retryable and do not create a generic business action.

5. Migration 031 adds `gmail_attachment_routing_corrections` and auditable supersession fields on `operations_tasks`. The correction function preserves the historical task and notification, marks the generic route for review/supersession, and emits an immutable `routing_superseded` event. It is idempotent and was not invoked during this implementation.

## Native verification evidence

The manual-only synthetic parent execution `1282` completed successfully and created child executions `1283`, `1285`, `1287`, `1289`, `1290`, `1291` and `1292` for the representative cases. No live Gmail request or Telegram dispatch was made.

| Case | Native result |
|---|---|
| Nested multipart with one PDF and unrelated text/image parts | Only the PDF candidate was accepted; unrelated parts were `skipped_unrelated`. The mocked attachment API branch returned valid `%PDF-` bytes. |
| Replay of previously completed attachment | `replay_ignored`; no second invoice, approval or notification was created. |
| Missing metadata/payload | `retrieval_failed` with durable event envelope. |
| Mocked provider metadata error | `retrieval_failed` with sanitized provider error classification. |
| Confirmed attachment-free message | `metadata_inspected`; no attachment processing branch. |
| Unauthorized label | `rejected_label` before provider data use. |

PostgreSQL verification after the tests:

- Migration maximum: `31`.
- Historical `operations_task#5`: still present and `pending`.
- Historical notification `67`: still present and `sent`.
- Routing correction rows: `0` (expected; live recovery was not run).
- Synthetic attachment rows: three completed records plus three duplicate/replay records referencing the same three document IDs; no new invoice identity was created by replay.

The previous Telegram reliability regression suite passed: envelope correlation, batch safety, invalid IDs, callback mapping and error routing.

## Controlled recovery procedure for email 76 — not executed

1. Keep Gmail Ingestion, Notification Dispatch and Telegram Polling inactive. Confirm no in-flight execution remains.
2. Confirm the message still carries the exact `NEXUS_OPS_TEST` label and use its existing Gmail message ID; do not search or retrieve unrelated mail.
3. Call `nexus_ops.record_gmail_attachment_routing_correction(76, <existing_message_id>, 'Invoice attachment supersedes the earlier generic operations route', 'gmail:<existing_message_id>:phase-4e-1-recovery')` through a controlled native recovery workflow. Do not delete task `5` or notification `67`.
4. Invoke the selective retrieval workflow with `mock_mode=false`, the original message ID, the exact label and bounded limits. Verify the metadata request, PDF part selection, attachment request, hash/idempotency result and invoice correlation before any dispatch is considered.
5. Confirm exactly one invoice/approval/outbox identity and that the correction/audit event exists. Leave Notification Dispatch inactive until a separate explicit live-dispatch approval is given.

## Repository and instance artifacts

The affected TypeScript sources, native JSON exports, migration 031 and this document are committed together. Native workflow validation is successful for the selective retrieval, Gmail Ingestion and synthetic parent sources. The native instance contains both authenticated Gmail HTTP nodes and matches the exported graph semantics.

