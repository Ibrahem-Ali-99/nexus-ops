# Phase 7B.5 — Limitations and future-work register

Compiled from committed Phase 7A–7B evidence. Items are limitations of the frozen implementation and evaluation, not a license to change production without a new approved phase.

## Accuracy and AI quality

| ID | Limitation | Evidence | Future work (not started) |
| --- | --- | --- | --- |
| L-AI-01 | Final email holdout is synthetic author-generated; 100% accuracy is not production mailbox proof | 7B.3F | Real mailbox / independent third-party evaluation under controlled activation |
| L-AI-02 | Invoice scanned exact match 0% (n=8 scored) on 7B.3F holdout | 7B.3F invoice summary | OCR pipeline improvement; keep trust boundary |
| L-AI-03 | Invoice overall exact match 47.5% (n=40); total_amount header 50% | 7B.3F | Field-level assist UX; do not equate exact match with autonomy |
| L-AI-04 | Sales strict exact match 45% (n=60); paraphrase-sensitive fields | 7B.3F / 7B.3D | Semantic scoring; retain qualification/CRM safety gates |
| L-AI-05 | Support category 87.3% on scored subset; availability vs access confusion possible | 7B.3F | Targeted category disambiguation without regressing priority |
| L-AI-06 | Human qualitative support draft quality unmeasured | 7B.3F | Operator draft rating study |
| L-AI-07 | Rejected candidates (invoice boundaries, sales_evidence, support_grounded) remain offline | 7B.3C/3D | Re-open only with frozen-val-first protocol |

## Security and authorization

| ID | Limitation | Evidence | Future work |
| --- | --- | --- | --- |
| L-SEC-01 | Prompt-injection detectors are heuristic; not immunity | 7B.3A, 7B.3C.1 | Continual adversarial refresh; keep human backstop |
| L-SEC-02 | EspoCRM HTTP uncertain-write recovery not proven | 7B.3A / 7B.3E gaps | Controlled HTTP reconciliation rehearsal |
| L-SEC-03 | Gmail OAuth scope URIs not confirmed; reconnect risk for modify/compose defaults | Phase 7A.3 | Confirm scopes before any reconnect; do not reconnect casually |
| L-SEC-04 | Residual container image advisories accepted for localhost | Phase 7A.3 | Patch rehearsal on restore host |
| L-SEC-05 | n8n encryption-key continuity residual | Phase 7A.3 | Production hygiene if off-host copies cannot be ruled out |

## Integration and operations

| ID | Limitation | Evidence | Future work |
| --- | --- | --- | --- |
| L-OPS-01 | Native Gmail / Telegram / live CRM write paths inactive and not re-validated as full E2E in 7B.3F | 7B.3E / 7B.3F | Bounded activation plan with invariants floors |
| L-OPS-02 | Native n8n workflow latency largely unmeasured vs direct inference | 7B.2D / 7B.3E | Native wall-time matrix under freeze-safe fixtures |
| L-OPS-03 | Single inference slot (`OLLAMA_NUM_PARALLEL=1`); concurrency raises latency | 7B.2D | Capacity planning; no silent parallel increase |
| L-OPS-04 | Incomplete single-runner native business matrix | 7B.3E | Class B localhost matrix |
| L-OPS-05 | Broader production hosting, failover, TLS, signing incomplete | 7A / 7B.3E class C | Replacement-host recovery program |
| L-OPS-06 | Post-incident write gap between backup cut and volume incident | Incident R5/R6 | Documented unrecoverable gap; process hardening |

## Commercial

| ID | Limitation | Evidence | Future work |
| --- | --- | --- | --- |
| L-COM-01 | Manual processing times unmeasured | 7B.4 | Execute time-study protocol |
| L-COM-02 | Electricity / wattage unmeasured | 7B.4 | Metered host study |
| L-COM-03 | Customer ROI not established | 7B.4 | Operator inputs → recalculate; no marketing as realized savings |
| L-COM-04 | Illustrative scenario nets are planning models only | 7B.4 results JSON | Keep labeled as illustrative |

## Explicit non-goals of Phase 7B.5

- No Phase 7C
- Public repository publication remains an owner-gated packaging decision
- No production configuration changes
- No new inference or integration campaigns
