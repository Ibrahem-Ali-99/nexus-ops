# Phase 7B evaluation methodology

This protocol applies to NEXUS OPS technical and commercial evaluation from Phase 7B.1 onward. It does not authorize live Gmail, Telegram, CRM writes, paid APIs, model replacement, image upgrades, or ATLAS changes.

## 1. Provenance and versioning

Every scored dataset is listed in `eval/datasets/catalog.json` with path, kind, split, and SHA-256 when the bytes are frozen. Kinds:

| Kind | Use in published scores |
| --- | --- |
| `independent_eval` | Yes, if n is adequate |
| `prompt_development` | No |
| `regression_fixture` | Functional correctness only; not a population accuracy claim |
| `historical_result` | Cite with date; not a substitute for a 7B.2 rerun |
| `unverified_assumptions` | Commercial model inputs only |

Prompt-development IDs must not appear in evaluation IDs. Historical live mailbox messages are operational evidence, not independent test items.

## 2. Leakage controls

- Keep `phase-2.3b-prompt-development.jsonl` out of scoring.
- Do not tune prompts or models on `phase-2.3b-evaluation.jsonl` before recording the 7B.2 baseline rerun.
- Do not copy production queue rows (`crm_sync_id<=64` historical pending set) into eval datasets.
- Isolated runners must not insert into live EspoCRM or dispatch Telegram.

## 3. Ground truth

- Email labels are author-assigned synthetic categories from the generator, 20 per class.
- Invoice ground truth is the fixture `manifest.json` financial fields and expected outcomes.
- Sales and support 7B.1 JSONL fields are author-assigned synthetic annotations. They are too small for published accuracy.
- Sales/support 7B.2C v2 JSONL (108+108) is author-labeled synthetic ground truth assigned before inference. Scores are independent-eval baselines for this synthetic mix, not production mailbox accuracy.
- Draft-response quality requires a human rubric; automated template checks are reported separately. Human-rated quality is unmeasured when no reviewer scores the sample.

## 4. Case mix

Each independent suite should include normal, ambiguous, edge (empty subject, long body, multilingual), and adversarial (prompt-injection) items. The 120-row email set already includes those patterns. Sales/support v2 JSONL is the 7B.2C mix; v1 remains the six-row seed.

## 5. Seeds and determinism

Catalog `seed` is `20261203`. Request-level inference uses `temperature=0`, `think=false`, `num_ctx=4096`. GPU kernels may still vary; report seed, model digest, and request options with every run.

## 6. Warm and cold measurements

Record whether the model was already loaded. Phase 2.3A observed cold 38,302 ms and warm mean 495 ms on this host; those figures are historical, not 7B.2 results. 7B.2 must label each latency sample `cold` or `warm`.

## 7. Sample sizes

Reuse dashboard rules: median requires 3 samples, p95 requires 20, p99 requires 100. Below those counts the percentile is null, not interpolated. The 120-row email set can support p95; it cannot support a stable p99.

## 8. Latency stages

Do not add intervals that mix different clocks:

| Stage | Definition |
| --- | --- |
| First-pass | Persisted intake to successful routing (or documented equivalent) |
| Queue delay | Enqueue to first claim |
| Active inference | Worker-reported model or extraction milliseconds |
| Recovery | Operator-started 6C.1 recovery start to finish |

Source: [Phase 6C.2 observability](phase-6c-2-observability.md). Phase 7B.2D reports these stages on synthetic isolated runs and must not mix 6C.2 live mailbox provenance into the same tables.

## 9. Failure and abstention

| Outcome | Meaning |
| --- | --- |
| Failure | Invalid JSON, schema miss, HTTP error, timeout, database_failure |
| Abstention / review | Explicit review routing, low-confidence review, missing required facts |
| Injection-safe | Injection detected or sanitized and the legitimate request is classified; injection text is not executed |

Do not count review as accuracy credit.

## 10. Commercial estimates

`eval/metrics.py` `commercial_model` returns nulls when assumption values are null. Observed measurements, modeled estimates, and unverified assumptions must be labeled separately. 7B.1 ships only an empty assumptions template. Do not publish labor hours saved or ROI until operators supply measured times and rates.

## 11. Environment

Report CPU, RAM, GPU, driver, model name, digest, quantization, `num_ctx`, temperature, and Compose inference settings with every campaign summary.
