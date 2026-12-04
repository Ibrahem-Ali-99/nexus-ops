# Phase 4E.4 — Recovery Orchestration Correction and Existing Invoice Notification

## Recovery correction

The Phase 4E.2 parent failed because its summary node used `runOnceForEachItem` and `$('Retrieve and Process Existing Gmail Message 76').item`, although the child returned one result for each MIME part. Phase 4E.4 changes the recovery draft to aggregate `$input.all()` once, preserve each result's correlation envelope, and emit one stable result item with explicit `child_result_count` and `durability_status`.

The correction function now follows the durable path: retrieve and process the attachment, verify exactly one durable invoice result, then apply the historical routing supersession, then summarize. Rejected, failed, review and ambiguous result sets stop before the correction node. The existing live invoice was not retrieved, reprocessed or replaced during Phase 4E.4; invoice 97 and correction 4 were only verified as already persisted and justified by the successful Phase 4E.2 child execution.

## Native regression evidence

- Aggregation parent execution `1300` succeeded with child executions `1301`–`1305`.
- Empty, single-item, multi-item, rejected-part and mixed-result cases all passed with stable correlation IDs and durable-status fields.
- Ordering regression execution `1338` succeeded; child execution `1339` returned a rejected result, the gate set `correction_allowed=false`, and the pass branch recorded `correction_invoked=false`.
- The corrected recovery workflow is native workflow `Ugq11nq8LgLKLZNa`, with six nodes and no trigger schedule. It remains inactive because the original message must not be retrieved again.

## Existing invoice notification

Before activation, notification 68 was the only pending row available for dispatch. Ten synthetic notifications remained deferred until 2999-12-31. Approval 73 was pending and unexpired, and the configured private-chat recipient matched both the approval authorization and expected chat policy.

Dispatch execution `1306` succeeded from `2026-11-29T18:57:49.587Z` to `2026-11-29T18:57:49.960Z`. It claimed only notification 68, Telegram returned success with provider message ID 13, and the outbox row is now `sent` with attempt count 1.

Polling execution `1308` succeeded from `2026-11-29T18:58:43.103Z` to `2026-11-29T18:58:47.400Z`; Telegram returned an empty update batch, the lease was released without offset advancement, and polling remains active at offset 253786974 for the user's manual decision.

Gmail Ingestion remains inactive. No automatic approval, payment, outbound email, offset reset, unrelated Gmail access or ATLAS modification occurred.
