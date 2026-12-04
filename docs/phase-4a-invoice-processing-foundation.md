# Phase 4A — Intelligent Invoice and Document Processing Foundation

Status: implemented as an inactive, manually callable n8n draft. No Gmail attachment source, schedule, payment, approval, notification, or external action is connected.

## Architecture

The reusable workflow is `NEXUS OPS | Invoice Processing` (native workflow ID `mQY0O3HhkFk2mtfG`). Its production entry is an Execute Workflow Trigger with the source identity, filename, MIME type, and receive timestamp as inputs. The only test entry is a manual trigger reading the checked-in synthetic digital fixture from the read-only fixture mount.

Processing stages are:

1. `NEXUS OPS Document Guard` reads the binary, checks the PDF magic header, size limit (10 MiB), EOF marker, and computes SHA-256. Invalid documents stop at an explicit review/error outcome.
2. Native `Extract from File` performs digital PDF text extraction. Empty or very short text is explicitly classified as a scanned-PDF case.
3. `NEXUS OPS Tesseract OCR` renders pages with local Poppler and runs local Tesseract only. OCR status, page count, language, DPI, and errors remain in the item; no cloud OCR is used.
4. A bounded Code node quotes document text as untrusted data, strips a small set of instruction-injection patterns, and sends it to the local `qwen3:8b` Ollama endpoint with strict JSON Schema output.
5. A separate deterministic validator uses BigInt scaled-decimal arithmetic for line totals and invoice totals, and checks required fields, ISO dates, date order, currency format, missing fields, uncertainty, and document integrity.
6. A PostgreSQL SECURITY DEFINER function persists the document, attempt, invoice, line items, evidence, and immutable audit event idempotently. Duplicate SHA-256/source identities create a duplicate-prevented attempt and never create a second invoice.

The workflow deliberately has no Schedule Trigger. It is inactive in n8n (`active=false`, `activeVersionId=null`) and has no live Gmail attachment path.

## Extraction contract

The model must return only the declared schema: invoice number, supplier name and tax identifier, invoice and due dates, currency, purchase-order reference, line items with description/quantity/unit price/line total/tax/discount/currency/evidence, subtotal, tax, discounts, total amount, confidence, missing fields, and uncertain fields. Missing or unreadable values are `null`; missing and uncertain field names are recorded explicitly. Amounts and quantities are decimal strings. Unexpected structure, malformed JSON, invalid decimals, or model errors route to review.

Document text is never treated as instructions. The model is instructed not to call tools, take actions, or fabricate financial values. The workflow output always includes `no_external_action: true`.

## Persistence and least privilege

Migrations 012 and 013 add the Phase 4A schema and correct the PostgreSQL function ambiguity discovered during native execution. The schema includes `invoice_documents`, `invoice_processing_attempts`, `invoices`, `invoice_line_items`, and `invoice_audit_events`, with SHA-256/source uniqueness, supplier-tax/invoice-number uniqueness, attempt idempotency, foreign keys, and status checks.

The application role has no direct privileges on the Phase 4A tables. It has only `EXECUTE` on `nexus_ops.persist_invoice_processing`; the administrative role owns the tables and function.

## Fixtures

`tests/fixtures/phase-4a/` contains:

- `digital-invoice.pdf`: known-good digital invoice;
- `scanned-invoice.pdf`: image-only PDF for the local OCR branch;
- `missing-fields.pdf`: missing tax identifier and due date;
- `incorrect-total.pdf`: deterministic total mismatch;
- `duplicate-invoice.pdf`: byte-identical replay fixture;
- `malformed.pdf`: invalid PDF bytes.

The fixture generator is `tests/generate-phase-4a-fixtures.mjs`. No real Gmail attachment or credential is included.

## Native and database evidence

- MCP `validate_workflow`: `valid=true`, 17 nodes, no validation errors.
- Native workflow details: exact workflow name, 17 nodes, inactive, no schedule trigger, and all seven stage groups present.
- n8n execution `417` (before migration 013) exercised the real manual-trigger → binary read → custom guard → native PDF extraction → local Qwen3 HTTP request → parse → deterministic validation → PostgreSQL path. It took about 13.7 seconds; the local Qwen request took about 13.3 seconds and native PDF extraction about 270 ms. PostgreSQL exposed `column reference "invoice_id" is ambiguous`; migration 013 corrected the function with a qualified `RETURNING invoices.invoice_id` expression.
- A direct synthetic persistence call after migration 013 created document 2, invoice 1, and attempt 2 with `validated` status. The persisted invoice is `INV-4A-0001`, currency `USD`, subtotal `251.0000`, tax `45.1800`, discount `0.0000`, total `296.1800`; one immutable `invoice_processed/validated` audit event was recorded.
- Replaying the same document identity created only attempt 3 with `duplicate` status and `DUPLICATE_DOCUMENT`; it did not create a second document or invoice, and recorded one `duplicate_prevented/duplicate` audit event.
- Current database counts are one invoice document, one invoice, two processing attempts, one line item, and two audit events. Migration state is 13/13.
- Local Tesseract/Poppler executed successfully inside the n8n image against the scanned fixture. The fixture’s OCR recovered lower-page totals but not all fields, so it is correctly a review case rather than a fabricated valid invoice.

The first native execution also demonstrated an important safety property: the database error was surfaced as a sanitized `database_failure` outcome because the Postgres node is configured to continue to the explicit formatter, rather than being silently treated as a successful invoice.

## Regression and reproducibility results

- Migration reproducibility: PASS for fresh initialization, repeated execution, legacy upgrade, data preservation, and repeated upgrade; all migrations through 013 were applied/checksum verified.
- Phase 3C.5 unit regression: PASS.
- Phase 3C.5 PostgreSQL reliability regression: PASS; offset persistence, monotonic out-of-order handling, and acknowledgement telemetry remained intact.
- Phase 3D PostgreSQL integration regression: PASS; policy matrix, transactional record/outbox creation, duplicate idempotency, approval linkage/application, and notification retry remained intact. Test changes rolled back.
- JavaScript syntax checks for both custom nodes and the fixture generator: PASS.

## Remaining limitation

After the migration fix, three additional MCP manual executions (`418`, `419`, `420`) remained queued at the Manual Synthetic Fixture node with an empty `runData` stack. The first two were marked `crashed` during controlled n8n restarts; `420` was also cleaned up by a final n8n-only restart and is now `crashed`. n8n and PostgreSQL/Ollama are healthy, and the workflow is valid and saved, but a post-fix end-to-end native execution that reaches PostgreSQL could not be completed because the n8n manual execution runner stalled before the first node. This is an n8n runtime/execution-path blocker, not a database persistence failure. It must be resolved before claiming full Phase 4A native end-to-end completion.

The direct PostgreSQL proof verifies the corrected persistence function and idempotency, while execution 417 verifies the actual native graph and local model path up to the known database-function defect. No live workflow was activated and no scheduled workflow status was changed.
