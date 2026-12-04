# Phase 4C — Secure Gmail Attachment Integration

## Scope and status

Phase 4C adds a dormant Gmail attachment boundary. The existing read-only `NEXUS OPS Gmail OAuth2` credential remains attached only to `NEXUS OPS | Gmail Ingestion`. The exact Gmail label restriction remains the label ID `Label_8285720738234938675`, with the normalized contract requiring `NEXUS_OPS_TEST` before an attachment is handed off.

The Gmail trigger intentionally remains `downloadAttachments: false`. The installed native Gmail node has a boolean all-attachments switch, not a part-level attachment operation. Enabling it would download unrelated attachments before a workflow can inspect them. The production adapter therefore exposes a dormant handoff for already-present binaries and forwards only PDF-claimed binaries. A subsequent controlled live milestone must either use a provider capability that fetches one attachment part by ID or explicitly approve the native all-attachments tradeoff.

The reusable workflow `NEXUS OPS | Gmail Attachment Intake` accepts one binary attachment from a parent workflow. The manual-only `NEXUS OPS | Gmail Attachment Synthetic Parent` reads repository fixtures and exercises the same parent-to-subworkflow path without Gmail access.

## Data and security contract

Each attachment carries:

- `gmail_message_id`, `gmail_thread_id`, `provider_attachment_id`
- exact `label_name`, file name, claimed MIME type, received timestamp
- a `correlation_id` linking the Gmail message, attachment and downstream invoice
- binary data only in n8n's bounded binary-data lifecycle

The custom Document Guard validates the actual PDF signature (`%PDF-` and `%%EOF`), computes SHA-256, enforces a byte ceiling and counts pages with local Poppler. `pdfinfo` is not present in the current n8n image, so the guard uses a bounded `pdftoppm` fallback and rejects an unavailable page count. Filenames are treated as metadata only; unsafe path/control characters are rejected. Document text remains untrusted and the existing Invoice Processing prompt-injection controls remain authoritative.

Migration 019 adds attachment intake, attempt and immutable audit tables. Migration 020 prevents invalid files from being classified as duplicate documents. Migration 021 allows multiple Gmail audit rows for one canonical document hash. Migration 022 records a same-provider-identity/different-hash conflict. Migration 023 qualifies the completion update to avoid a PL/pgSQL output-column collision. Migration 024 re-enters queued records through the bounded workflow path for recovery.

`invoice_documents.sha256` remains the canonical document-level uniqueness constraint. Gmail attachment rows are intentionally not unique on hash: two emails may carry the same document, and each receipt must remain auditable without creating another invoice or approval.

No attachment content is copied to PostgreSQL. n8n binary data is deleted according to the existing execution/binary-data retention policy; the database retains only metadata, hashes, statuses, correlation IDs, evidence references and sanitized error codes. Workflow logs and reports do not print document bodies or credentials.

## Native synthetic verification

Final parent execution: `567` (manual, success), with 11 integrated sub-executions. Recovery execution: `593` (manual, success), re-entering the previously queued positive row through the corrected completion path. Hash-conflict regression execution: `581` (manual, success).

| Case | Native result | Evidence |
|---|---|---|
| Unique digital PDF | persisted, then duplicate on the second email | attachment 33 → document 85 → invoice 84; one canonical invoice |
| Scanned PDF | duplicate prevented before re-processing | actual attachment guard/page count ran; existing Phase 4A native OCR regression remains the OCR evidence |
| Two PDFs in one email | independent attachment outcomes | separate provider attachment IDs and correlation IDs |
| Non-PDF payload | rejected | `UNSUPPORTED_FILE_TYPE` |
| Malformed PDF | rejected | `PDF_HEADER_INVALID` |
| Oversized document | rejected | caller ceiling `100000` bytes → `DOCUMENT_TOO_LARGE` |
| Same document through another email | duplicate prevented | same canonical document ID 85, no new invoice |
| Same provider attachment replay | replay ignored | no second attachment row or invoice |
| Same provider identity with changed bytes | explicit conflict | `attachment_identity_hash_conflict` immutable audit event |
| Retrieval failure | rejected and auditable | `BINARY_DATA_UNAVAILABLE` |
| Queued recovery | completed as duplicate | attachment 33 moved from `queued` to `duplicate` through native retry path |

The unique synthetic invoice was extracted and persisted by the existing Invoice Processing workflow:

- invoice `INV-4C-0001`, invoice ID 84, document ID 85
- validation `valid`, processing `validated`
- extraction attempt latency 12,999 ms
- reconciliation ID 36, status `supplier_mismatch`, latency 9 ms
- no payment, outbound email, Telegram notification or irreversible action

Final PostgreSQL report after recovery:

- schema migration version: 24
- Phase 4C attachment rows: 18 `duplicate`, 18 `rejected`, 0 `queued`, 0 `processing`, 0 `retryable`
- attachment audit events: 15 intake records, 21 duplicate-prevention records, 2 hash-conflict records, 1 processing-completed record
- synthetic invoice attempts: validated attempt 104 at 12,999 ms; duplicate recovery attempt 105 at 5,937 ms
- reconciliation: `supplier_mismatch`, 9 ms

The earlier Phase 3C.7 Telegram regression, Phase 3D business regression and migration reproducibility suites all passed. Migration reproducibility passed fresh initialization, repeat execution, legacy upgrade, data preservation and repeat execution through version 24.

## Repository-to-instance parity

Native workflow definitions were validated through the NEXUS OPS MCP server and exported after the final updates:

- Gmail Ingestion: inactive, exact label ID, `downloadAttachments: false`, seven nodes
- Gmail Attachment Intake: inactive, 12 nodes, binary guard → attachment persistence → Invoice Processing → Reconciliation
- Gmail Attachment Synthetic Parent: inactive, six nodes, manual-only local fixture harness
- Invoice Processing and Invoice Reconciliation remained inactive
- Notification Dispatch and Telegram Update Polling remained inactive

The service health check remained healthy for n8n, PostgreSQL and Ollama. No ATLAS workflow or unrelated business record was modified.

## Subsequent controlled live invoice test procedure

1. Keep Gmail Ingestion, Invoice Processing, Invoice Reconciliation, Notification Dispatch and Telegram Update Polling inactive unless the specific test requires them. Confirm n8n, PostgreSQL and Ollama health and migration version 24.
2. Confirm the read-only Gmail credential, the exact `NEXUS_OPS_TEST` label ID and an empty test label. Do not enable attachment download while unrelated attachments could be present.
3. Resolve the part-level Gmail retrieval mechanism. It must fetch only a designated PDF attachment by Gmail message/part ID, enforce the byte/page/message limits before persistence, and preserve the Gmail message and attachment IDs. If only the native all-attachments switch is available, stop and obtain explicit approval for that changed risk posture.
4. Use a synthetic or manually approved test email with exactly one PDF invoice attachment and no unrelated files. Do not modify, archive, mark read or relabel the message.
5. Activate only the required dormant workflows for the controlled window. Verify the attachment row, hash, document row, invoice row, reconciliation outcome, audit events and absence of duplicate finance/approval records.
6. For a discrepancy, leave the invoice in review/reconciliation-discrepancy state. Do not send Telegram, email, payment or other external actions as part of this foundation test.
7. Deactivate the workflows after the evidence is captured and retain only sanitized execution IDs, hashes, statuses and timings.
