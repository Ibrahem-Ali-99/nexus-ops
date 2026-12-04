# Phase 7B.2B — Invoice intelligence and financial reconciliation benchmark

Resume from `cc8d6a467e23aac57202830493ffc475e3effd2c`. Email classifier was not changed. The live gate stayed closed. Gmail, Telegram, CRM, payments, prompts, models, images, and ATLAS were not changed.

**These scores are regression-fixture results on author-generated Phase 4 PDFs. They are not real-world invoice generalization.**

## Freeze

| Item | Value |
| --- | --- |
| Manifest | `eval/datasets/invoice-fixture-manifest-v1.json` SHA-256 `29bd6c91a18619e2fb9faaa47167081f47cb1eb8931f4525d0912c21d3185c9b` |
| Documents | 22 PDFs (21 scored for extraction; 1 malformed) |
| Ground truth | Manifest header fields, line items, expected validation, expected reconciliation |
| Prompt | Production `phase-4d-1-v2-split-header-lines` SHA-256 `a62cfc2636cbbe6b4d0882b0ae789b3b48153d761dac8f9a0450560010d66fa7` |
| Model | `qwen3:8b` digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`, Q4_K_M |
| Inference | `think=false`, `temperature=0`, `num_ctx=8192`, `num_predict=768`, sequential header then line calls |
| OCR | Production Tesseract node: `eng`, DPI 220, max 20 pages; OCR if native text length `<40` |
| Guard | Production Document Guard: 10 MiB, 20 pages, PDF magic/EOF |
| Arithmetic | Production BigInt 4-decimal JS validator; PostgreSQL `NUMERIC` in `reconcile_invoice` |

No prompt, threshold, model, or container change was made during the run.

Functional regression fixtures (4A/4C/4D/4D.1/4E-live) are distinct from an independent evaluation corpus. 4E-live is a mailbox-demonstration PDF; this phase did not retrieve Gmail.

## Reproduce

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\run-phase-7b-2b-invoice-benchmark.ps1
```

The script hashes the frozen PDFs, confirms the Ollama digest from `http://ollama:11434/api/tags` inside n8n, unloads `qwen3:8b` for an isolated cold extraction, processes every fixture with the production custom nodes plus local Ollama, runs `eval/invoice_reconciliation_benchmark.sql` in a single `BEGIN`/`ROLLBACK`, reconciles extracted payloads against disposable POs in per-document rollback transactions, then runs `tests/phase-7a-invariants.sql`. It does not execute n8n workflows.

## Document processing

| Outcome | Count |
| --- | ---: |
| Documents | 22 |
| Guard valid (expected valid) | 21/21 |
| Malformed rejected (`PDF_HEADER_INVALID`) | 1/1 |
| Page count 1 | 21 valid PDFs |
| Structured header+line JSON valid | 21/21 |
| Extraction HTTP/schema failures | 0 |
| Native `pdftotext` | **not available** in the n8n PATH (`spawn pdftotext ENOENT`) |
| OCR invoked | 21/21 valid PDFs (production short-text rule) |

The isolated runner uses Poppler `pdftotext` as a stand-in for n8n **Extract from File**. `pdftotext` is not on the n8n image PATH, so every valid PDF took the Tesseract branch. Native-text versus scanned is still labeled by fixture construction, but this run did **not** measure production pdf.js text extraction. Scanned-image PDF `tests/fixtures/phase-4a/scanned-invoice.pdf` is the only true image-only fixture (n=1).

## Extraction quality (n=21 scored; failures kept in the denominator)

Wilson 95% CI on document-level exact match. n=21 is small.

| Metric | Value |
| --- | ---: |
| Document-level exact match | **14/21 (0.667)**, 95% CI 0.454–0.828 |
| Structured JSON valid | 21/21 |
| Native-text fixtures exact | 14/20 (0.70) |
| Scanned-image exact | 0/1 |
| Header invoice number / supplier / dates / PO / currency / subtotal | 20/21 |
| Header tax / discounts / total | 21/21 |
| Line identifier, description, qty, unit price, line total | 27/41 field instances |

The 21st header miss is the scanned fixture (OCR). The seven non-exact documents are the six Phase 4A native invoices plus the scanned twin: headers and money totals matched, but the line model put the item name in `item_identifier` and left `description` empty. Phase 4A PDFs contain no SKU. Phase 4D/4D.1/4E table and multiline SKU layouts were header-and-line exact except that OCR often listed totals in `uncertain_fields`, which the deterministic validator treats as review.

Financial amounts on 4A incorrect-total fixtures were extracted as printed (`351.00`, `999.00`) and failed JS total checks as designed.

## Deterministic reconciliation (isolated rollback)

Disposable `PO-7B2B-*` rows were created inside one transaction and rolled back. Operational invoice count stayed **105**. Pending/claimed notification outbox count stayed **23**. `create_invoice_approval_and_notification` was not called. No payment.

| Case | Expected | Actual |
| --- | --- | --- |
| exact three-way match | matched | matched |
| missing PO | missing_purchase_order | missing_purchase_order |
| supplier mismatch | supplier_mismatch | supplier_mismatch |
| unit-price discrepancy | price_mismatch | price_mismatch |
| quantity over order/receipt | quantity_mismatch | quantity_mismatch |
| incorrect totals (valid-looking lines) | human_review_required | human_review_required |
| missing goods receipt | missing_goods_receipt | missing_goods_receipt |
| currency mismatch | currency_mismatch | currency_mismatch |
| partial receipt | partially_matched | partially_matched |
| two partial invoices (4 then 3 on received 6) | partially_matched then quantity_mismatch | same |
| unknown SKU | quantity_mismatch (`ITEM_NOT_FOUND`) | quantity_mismatch |
| review validation status | human_review_required | human_review_required |
| duplicate reconcile | duplicate_invoice | duplicate_invoice |
| AI-confidence price discrepancy | price_mismatch | price_mismatch |

**15/15 correct. Critical false accepts (`matched` on a material discrepancy): 0.**

PostgreSQL server-side arithmetic overrode a claimed-valid inflated total to `review`, and `reconcile_invoice` then returned `human_review_required`, not `matched`. AI-generated price errors cannot bypass the matcher.

Approval policy derived from Phase 4D (not executed): `matched` → pending approve request; any other status → pending review. Payment stays false. Telegram would only enqueue a pending outbox row.

Extracted-document reconciliation used throwaway ACME two-SKU POs so operational receipts were not reused. That clone is valid for 4D-family SKU invoices: all four price-mismatch PDFs still reconciled `price_mismatch` (0 false accepts). Several otherwise-correct matched PDFs became `human_review_required` because OCR `uncertain_fields` marked validation review. 4A/4C extracted recon against the 4D PO template is not a like-for-like PO match and is not scored as matcher failure.

## Performance (direct processing, not n8n workflow latency)

Sample-size rules: p50 needs n≥3, p95 n≥20, p99 n≥100. Missing percentiles are null.

| Stage | n | mean | p50 | p95 | p99 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Guard | 22 | 60 ms | 60 ms | 75 ms | null |
| `pdftotext` attempt | 21 | 1 ms | 1 ms | 1 ms | null |
| OCR | 21 | 892 ms | 842 ms | 1188 ms | null |
| Header inference | 21 | 2365 ms | 2437 ms | 2677 ms | null |
| Line inference | 21 | 2806 ms | 2835 ms | 3382 ms | null |
| Direct document total | 22 | 5849 ms | 6295 ms | 7025 ms | null |
| Synthetic reconcile | 15 | 0.5 ms | 0 ms | null | null |

- Isolated cold after `ollama stop`: **15856 ms** wall; header `load_duration` **8484 ms**
- 22-document wall: **128.8 s** (~0.17 docs/s sequential)
- Bottleneck: two warm Qwen calls per document, then OCR (~0.8–1.2 s)
- GPU snapshots (n=30, 2 s): util 0–94% (mean 60%), VRAM 2514–8920 / 12227 MiB
- Host CPU LoadPercentage 16–82% (mean 57%); **process RAM was not sampled**
- n8n graph latency: **not measured**

## Coverage gaps

An independent vendor-invoice set is required before publishing production extraction accuracy. Needed mix: multi-page scans, real OCR noise, non-USD, more than two lines, handwritten/stamped PDFs, duplicates across suppliers, and invoices without POs. Current n=22 / 1 scanned image cannot support that claim.

## Findings (measured)

1. Deterministic three-way match and duplicate suppression worked on isolated fixtures; material discrepancies were not accepted.
2. Split header/line JSON schema held: 21/21 valid objects, 0 truncated `done_reason=length` failures in this set.
3. Phase 4A invoices without SKUs fail line-level exact match because the line prompt requires a product code.
4. OCR `uncertain_fields` on totals forces review even when extracted decimals match ground truth.
5. This host’s n8n image has Tesseract/pdftoppm but not `pdftotext`, so the isolated native-text path was not exercised.

## Improvement hypotheses (not implemented)

1. Install or invoke the same pdf.js extractor the workflow uses so native PDFs are not forced through OCR.
2. Allow null `item_identifier` when the document has no SKU; keep SKU mandatory only when a code is evidenced.
3. Keep OCR uncertainty as evidence without automatically failing validation when decimal arithmetic already matches.
4. Build a labeled independent invoice eval set (tens of real-layout documents per class) before any prompt or threshold change.
5. Measure full n8n workflow wall time in a disposable execution, separately from direct Ollama+OCR.

## Safety

- Live gate closed; scheduled workflows inactive
- Invoice and outbox row counts unchanged after rollback
- Phase 7A invariants passed after the run
- Sequence values for invoice IDs may have advanced (PostgreSQL sequences do not roll back); no financial rows remained

## Deliverables

- `eval/invoice_benchmark.js`, `eval/invoice_reconciliation_benchmark.sql`, `eval/summarize_invoice_benchmark.py`
- `eval/datasets/invoice-fixture-manifest-v1.json`
- `eval/results/phase-7b-2b-invoice-cases.json`
- `eval/results/phase-7b-2b-invoice-summary.json`
- `eval/results/phase-7b-2b-reconciliation.json`
- `eval/results/phase-7b-2b-extracted-reconciliation.json`
- `eval/results/phase-7b-2b-cold.json`
- `scripts/run-phase-7b-2b-invoice-benchmark.ps1`
