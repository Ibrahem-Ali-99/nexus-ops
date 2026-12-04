# Phase 4D.1 — Invoice Extraction Reliability and Demonstration Readiness

Date: 2026-11-29
Base commit: `a2c88d17809ae9f87aa0ca3ad702efbf4f065676`

## Root cause

Native execution 640 on the original matched PDF produced HTTP 200 from local `qwen3:8b`, but the response ended with `done_reason: "length"` and `eval_count: 768`, exactly equal to `num_predict`. The PDF text extraction was complete, clean, and one page; the JSON was cut off inside nested line-item evidence. The original single-call schema duplicated free-form evidence for every line and made truncation more likely. The failure was output truncation caused by request/schema configuration, not corrupted PDF text or an external service.

The captured metadata was: `prompt_eval_count=361`, `eval_count=768`, `total_duration_ns=20279596899`, `load_duration_ns=10535730039`, HTTP 200, `done=true`, `done_reason=length`.

## Correction

The invoice workflow now makes two bounded local structured calls:

1. Header/supplier/date/currency/PO/totals extraction.
2. Line-item-only extraction with an explicit SKU/product-code contract.

Both calls use Qwen3:8b, JSON Schema, `temperature=0`, `num_ctx=8192`, and `num_predict=768`. The parser independently validates both JSON objects, records finish and inference metadata for each call, and merges only the applicable field-status contract. Header `missing_fields` remain authoritative; header concepts echoed by the line-only model cannot invalidate a complete header. Deterministic JavaScript and PostgreSQL arithmetic remain the financial authority. Missing or uncertain values still route to review; no fixture-specific values are inserted.

## Native verification evidence

The actual native parent workflow `WJiwc8tTywQ4bO5L` executed the real parent → selective Gmail retrieval → attachment intake → invoice processing → reconciliation → approval integration path. Parent execution `715` completed successfully and spawned the three child paths. The final invoice-processing executions were:

| Fixture | Invoice | Native invoice execution | Extraction | Validation | Reconciliation | AI latency |
|---|---|---:|---|---|---|---:|
| table matched | `INV-4D1-MATCH-0005` | `718` | 2 lines; both SKU identifiers | valid | matched | 5,271 ms |
| table discrepancy | `INV-4D1-DISCREPANCY-0003` | `723` | 2 lines; both SKU identifiers | valid | price_mismatch | 5,185 ms |
| multiline matched | `INV-4D1-MATCH-0006` | `728` | 2 lines; both SKU identifiers | valid | matched | 5,219 ms |

All six Qwen calls returned HTTP 200, `done=true`, and `done_reason=stop`. No final run returned malformed JSON or `done_reason=length`. The persisted reconciliation latencies were 4 ms, 1 ms, and 1 ms respectively.

Approval integration executions `720`, `725`, and `730` created approval IDs `70`, `71`, and `72`, with notification outbox IDs `64`, `65`, and `66`. Outbox status remained `pending`; no Telegram delivery or external action occurred. Matched invoices persisted as `approval_status=pending` and `internal_followup_status=blocked`, which is the approval-ready state. The discrepancy persisted as `price_mismatch` and remains pending human review.

## Duplicate prevention

Repeating the exact same r3 parent batch as execution `731` produced no new invoice-processing or approval-integration executions. Attachment-intake executions `733`, `735`, and `737` returned `replay_ignored`, `duplicate=true`, and reused document IDs `95`, `96`, and `97`. PostgreSQL contains exactly one invoice, document, reconciliation result, approval link, and outbox row per final fixture.

Each final fixture has one invoice audit event, one reconciliation audit event, one approval-created event, and two attachment audit events (initial completion plus replay prevention). The final attachment records are `completed` with `attempt_count=1`.

## Fresh controlled live-test preparation

The fresh matched PDF is:

`D:\NEXUS OPS\tests\fixtures\phase-4d-1\phase-4d1-r3-matched-table.pdf`

Container path for the synthetic/native harness:

`/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-r3-matched-table.pdf`

Its reproducible PO/receipt seed is migration `030_nexus_ops_phase_4d_1_additional_fixture_pos.sql`: PO `PO-4D1-1002`, receipt `GR-4D1-1002`, supplier tax identifier `TAX-ACME-001`, USD, fully received.

Suggested exact controlled email (do not send during this phase):

Subject: `NEXUS_OPS_TEST Phase 4D.1 matched invoice INV-4D1-MATCH-0005`

Body:

`Controlled NEXUS OPS test message. Process the attached PDF invoice only. Do not send email, initiate payment, or perform any external action.`

Expected extracted fields:

- Invoice number: `INV-4D1-MATCH-0005`
- Supplier: `ACME Industrial Supplies Ltd`
- Tax identifier: `TAX-ACME-001`
- Invoice date: `2026-11-24`
- Due date: `2026-12-24`
- Currency: `USD`
- PO: `PO-4D1-1002`
- Lines: `SKU-HOST-01` × 10 @ `12.50`; `SKU-SSD-01` × 5 @ `20.00`
- Subtotal `225.00`, tax `40.50`, discount `0.00`, total `265.50`

Expected outcome: valid extraction, deterministic arithmetic pass, three-way reconciliation `matched`, one approval request in pending state, one pending notification-outbox row, no payment, no outbound email, and no irreversible action.

## Safety and status

Migrations are reproducible through version 030. The corrected source workflows validate natively (Invoice Processing: 27 nodes; synthetic parent: 7 nodes) and the repository exports were refreshed from the native drafts. Gmail Ingestion, Telegram Update Polling, Telegram Notification Dispatch, and all scheduled workflows remain inactive. No live Gmail attachments or Telegram notifications were retrieved or sent. ATLAS was not modified.
