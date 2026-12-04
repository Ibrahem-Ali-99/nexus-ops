# Phase 4B — Purchase Order and Invoice Reconciliation

Phase 4B adds deterministic three-way reconciliation to the Phase 4A invoice foundation. The reusable native workflow is `NEXUS OPS | Invoice Reconciliation` (native ID `tntfnKg7zFTg6mH7`). It is inactive and has no schedule. Phase 4A now invokes it after durable invoice persistence through the native `Execute Workflow` node; the Phase 4A workflow remains inactive.

## Data model and authority

Migration 014 creates suppliers, purchase orders, purchase-order lines, goods receipts, receipt lines, canonical reconciliation results, reconciliation attempts, and reconciliation audit events. Migrations 015–018 are checksum-tracked corrections found by native execution:

- 015 and 016 qualify PL/pgSQL references that collided with `RETURNS TABLE` output names.
- 017 preserves the Phase 4A description fallback when an extractor did not persist `item_identifier`.
- 018 preserves an explicit extracted `item_identifier` through Phase 4A persistence while retaining the description fallback for legacy rows.

The matcher uses PostgreSQL `NUMERIC` arithmetic and an advisory transaction lock per invoice. A canonical invoice can have only one result. Concurrent or repeated calls create a duplicate attempt/audit event and return `duplicate_invoice`; they do not create a second reconciliation result. Audit rows are append-only through an immutability trigger.

Default tolerances are explicit and persisted with each result: quantity absolute `0.000001`, unit-price absolute `0.01`, and amount absolute `0.01`. A caller may provide a JSON tolerance object, but values are parsed as non-negative decimal strings. No LLM participates in matching or arithmetic.

Statuses are `matched`, `partially_matched`, `missing_purchase_order`, `missing_goods_receipt`, `quantity_mismatch`, `price_mismatch`, `currency_mismatch`, `supplier_mismatch`, `duplicate_invoice`, and `human_review_required`. Discrepancy details preserve expected, received, previously invoiced, and observed values where applicable.

## Native workflow evidence

The workflow was validated natively at six nodes with a manual synthetic trigger and the production `Execute Workflow Trigger`. Direct MCP execution of the latter is intentionally unsupported by the MCP runner, but the actual parent-to-subworkflow path was exercised by Phase 4A execution 515: `Persist Invoice Processing` → `Prepare Invoice Reconciliation Dispatch` → `Run Invoice Reconciliation` → `Format Invoice With Reconciliation` → `Finalize Invoice Processing Outcome`.

The first integrated parent run exposed and corrected a native string-schema mapping issue (`invoice_id` was mapped as a number to a string input). The corrected run completed successfully and returned the durable `duplicate_invoice` result for the already-seen synthetic invoice.

Corrected isolated native reconciliation results:

| Case | Native result | Reconciliation latency |
|---|---|---:|
| Exact three-way match | matched | 6 ms |
| Missing PO | missing_purchase_order | 0 ms |
| Supplier mismatch | supplier_mismatch | 1 ms |
| Unit price mismatch | price_mismatch | 1 ms |
| Excess quantity | quantity_mismatch | 1 ms |
| Partial delivery | partially_matched | 5 ms |
| Multiple partial invoices A/B | partially_matched → matched | 1/1 ms |
| Currency mismatch | currency_mismatch | 1 ms |
| Missing goods receipt | missing_goods_receipt | 8 ms |
| Human review / invalid validation | human_review_required | 1 ms |
| Decimal rounding within tolerance | matched | 1 ms |
| Duplicate replay | duplicate_invoice | 0 ms |

A concurrent native submission test produced one canonical result and one `duplicate_invoice` result for the same invoice, with no second canonical row. A controlled PostgreSQL interruption caused the MCP runner to return HTTP 503 (`Database is not ready!`); after PostgreSQL returned healthy, the same workflow completed successfully with a durable duplicate outcome.

The synthetic Phase 4B run set contains 15 purchasing orders and 14 receipts. Earlier pre-correction fixture attempts remain in the database because reconciliation audit history is immutable; they are retained as evidence and are excluded from the corrected case table above.

## Verification

- PostgreSQL migrations verified through version 18; fresh initialization, repeated execution, and legacy upgrade/data-preservation checks passed with dynamic version assertions.
- Phase 3C.5/3C.7 Telegram reliability regression passed.
- Phase 3D business integration regression passed.
- Native workflow validation passed for Phase 4B and the 25-node Phase 4A workflow.
- Export JSON parsed successfully and repository-to-instance exports were refreshed from the native drafts.
- `reconcile_invoice` is `SECURITY DEFINER`; the application role has `EXECUTE` on the function and no direct `SELECT` on the new purchasing tables.
- Gmail Ingestion, Notification Dispatch, Telegram Update Polling, and Invoice Processing remain inactive. No payment, notification, Gmail retrieval, or ATLAS action occurred.

## Limitations

The MCP execution surface cannot directly inject inputs into an `Execute Workflow Trigger`; native manual execution and the real Phase 4A parent-to-subworkflow call were used instead. Live Gmail attachments, payment actions, and Telegram delivery remain intentionally out of scope.
