# Phase 4A.1 — Invoice Workflow Execution Reliability and Verification

Status: verified native execution after the Phase 4A fixes. The workflow remains inactive and has no schedule or live Gmail attachment source.

## Root cause

The MCP manual executor was not the blocker. A two-node native manual control workflow completed successfully (execution 421), as did native file-read, binary-storage, custom-guard, PDF-extraction, mixed-trigger, branch-convergence, and local HTTP controls (executions 423–426, 429, 432, and 434).

The apparent `Manual Synthetic Fixture` stall was caused by n8n not saving per-node progress while the run was active; the execution stack continued to display the initial trigger until completion. The actual delay was the local Ollama structured-output call. With the original schema request, Qwen cold inference took 152.7 seconds in one successful run, while overlapping/stale requests exhausted the n8n 180-second HTTP timeout and retried twice. Ollama logged HTTP 500 responses at the three-minute boundary. Execution 422 eventually completed after 362.5 seconds with an explicit extraction failure and review outcome; it did not silently succeed.

The workflow also requested `num_ctx:8192` while Compose configured `OLLAMA_CONTEXT_LENGTH=4096`. The request is now aligned to 4096, structured output is bounded with `num_predict:768`, and retry-on-fail is disabled for the model call so a single inference failure becomes a bounded review outcome rather than a duplicate six-minute retry sequence. No n8n security setting or internal database table was changed.

## Corrective changes

- Corrected the checked-in SDK graph so both OCR and digital paths converge only after extraction/validation and before persistence. The previous builder could attach persistence directly to the scanned branch while the n8n draft had already been manually repaired.
- Added `Route Valid PDF` immediately after the SHA-256 document guard.
- Added `Prepare Invalid Document Review`; malformed or oversized/non-PDF documents bypass PDF extraction, OCR, and AI, and persist an explicit invalid review outcome.
- Aligned Qwen context to 4096 tokens and bounded output to 768 tokens.
- Disabled redundant HTTP retries while preserving the 180-second cold-start allowance and explicit `continueRegularOutput` review handling.
- Restored native synthetic reader default to `digital-invoice.pdf` after fixture testing.

## Native execution evidence

| Fixture / execution | Native result | Persistence | Total latency |
|---|---|---|---:|
| `native-digital-invoice.pdf` / 440 | valid structured extraction, deterministic validation valid | document 3, invoice 2, attempt 8 | 5.41 s |
| `scanned-invoice.pdf` / 441 | Tesseract succeeded; incomplete OCR routed to review | document 4, invoice 3, attempt 9 | 3.03 s |
| `malformed.pdf` / 443 | guard rejected file; extraction skipped | document 5, invoice 4, attempt 10, invalid | 62 ms |
| `missing-fields.pdf` / 445 | exact missing tax identifier and due date routed to review | document 7, invoice 6, attempt 12 | 5.38 s |
| `digital-invoice.pdf` replay / 446 | duplicate prevented; no second invoice | attempt 13 only | 5.57 s |
| `native-incorrect-total.pdf` / 449 | extracted successfully; deterministic `TOTAL_MISMATCH` review | document 8, invoice 7, attempt 16 | 5.30 s |

The earlier `incorrect-total.pdf` / 444 run also completed end-to-end, but the model returned no usable JSON after two retries; the workflow persisted a review outcome in 362.5 seconds. After bounding output and removing retries, the fresh `native-incorrect-total.pdf` run exercised the arithmetic validator directly and reported `TOTAL_MISMATCH` in 5.30 seconds.

## Measured extraction and validation

- Known-good digital invoice: 11/11 scalar fields correct and 8/8 line-item fields correct; strict JSON structure valid; confidence 1.0.
- Known-good digital invoice: deterministic validation valid and persisted as validated.
- Scanned invoice: local OCR status succeeded in 711 ms, but only lower-page totals were recovered; the model/validator correctly produced a review result rather than fabricating fields.
- Missing-fields invoice: both expected missing fields were detected; review result persisted.
- Incorrect-total invoice: all fields were extracted on the fresh fixture and deterministic arithmetic detected the mismatch; review result persisted.
- Malformed invoice: integrity validation correctly classified it invalid before PDF extraction.
- Duplicate submission: same SHA-256 produced a duplicate-prevented attempt and no second invoice.
- Across the six required behavioral cases (valid, scanned/review, malformed/invalid, missing/review, incorrect/review, duplicate), the native outcome classification was 6/6 correct. Only the known-good digital case was accepted as valid; the other five were safely non-valid outcomes.
- Human-review/invalid routing was 4/6 cases (66.7%); one case was accepted as valid and one was handled as a duplicate without creating a new invoice.

## Database and parity checks

PostgreSQL reports migration state 13/13, six invoice documents, seven invoices including review/invalid records, and 16 processing attempts from the synthetic history. The actual final Phase 4A.1 runs added validated, review, invalid, mismatch-review, and duplicate audit events without external actions. The application role still has no direct Phase 4A table privileges.

The native workflow is `mQY0O3HhkFk2mtfG`, version `c8acebf7-ddc0-4ff0-a355-42181177d159`, with 19 nodes, eight readable groups, `active=false`, and `activeVersionId=null`. MCP validation of the corrected source is valid with 19 nodes. The only remaining canvas warning is pre-existing/unavoidable for the single branching `Route Valid PDF` node, which cannot form a single-entry/single-exit group by itself.

No Gmail attachments were retrieved, no scheduled workflow was activated, no payment or outbound message was sent, and ATLAS was not modified.
