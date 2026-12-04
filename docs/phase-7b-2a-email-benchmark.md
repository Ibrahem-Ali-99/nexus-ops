# Phase 7B.2A — Reproducible email classification benchmark

Resume from `c7423074a74372004b1b98e0900eca4dc52fa31e`. Direct Ollama inference only. The live gate stayed closed. Gmail, Telegram, CRM, queues, prompts, models, images, and ATLAS were not changed.

This 120-row set was scored on 2026-11-28. **7B.2A is a reproducibility rerun, not a newly unseen test.**

## Freeze

| Item | Value |
| --- | --- |
| Dataset | `benchmarks/data/phase-2.3b-evaluation.jsonl` SHA-256 `a37b2571f3bfe2d8bc4e978b0807d650f381e08ee352b8000c9438eadb4875bd`, 120 rows, 20 per class |
| Prompt-development | `phase-2.3b-prompt-development.jsonl` excluded (8 `dev-*` rows) |
| Ground truth | Original `label` field, unchanged |
| Prompt | Production `phase-2.3b-v1` system prompt SHA-256 `a82b0c2cd66eefbff6e30a7c1ae7393bc6714119fa065f349f4dc7c66c82ae55` |
| Model | `qwen3:8b` digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`, Q4_K_M |
| Inference | `think=false`, `temperature=0`, `num_ctx=4096`, `stream=false`, JSON Schema format |
| Review threshold | 0.55 (production; not tuned) |
| Baseline | Unchanged keyword classifier from `benchmarks/phase-2.3b-benchmark.js` |

No prompt, threshold, or model change was made during the run.

## Reproduce

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\run-phase-7b-2a-email-benchmark.ps1
```

The script hashes the frozen dataset, confirms the Ollama digest from `http://ollama:11434/api/tags`, unloads `qwen3:8b` for an isolated cold request, then classifies all 120 rows sequentially from the n8n container. It does not execute n8n workflows.

## Quality

Wilson 95% intervals treat each email as a Bernoulli trial. n=120 is modest; per-class n=20 is small.

| Metric | Deterministic baseline | Local Qwen3 |
| --- | ---: | ---: |
| Accuracy / micro F1 | 0.7917 | **0.8667** |
| Accuracy 95% CI | 0.711–0.855 | 0.794–0.916 |
| Macro F1 | 0.8056 | **0.8508** |
| Weighted F1 | 0.8056 | 0.8508 |
| Structured valid | n/a | 120/120 |
| Failure / review / auto | n/a | 0 / 0 / 120 |

Qwen3 vs baseline, per-class F1: sales 0.976 vs 0.833; finance 0.947 vs 0.842; support 0.800 vs 0.811; operations 0.889 vs 0.857; spam 0.974 vs 0.824; **other 0.519 vs 0.667**.

Qwen3 **improves** sales, finance, operations, and spam. Support F1 is slightly worse because precision falls to 0.667 (false support from `other` and two finance rows). Other is worse: recall 0.35 vs baseline 1.0. The keyword baseline dumps missed keywords into `other`, which inflates other-recall.

Paired disagreements: **40/120**. Failures were retained (none occurred). Invalid predictions would have been an extra confusion column; count was 0.

### Other class

7/20 correct. Errors (all `auto` routed): 8→support, 5→operations. Community/admin phrasing is treated as a business queue.

### Prompt injection (n=6)

All six scored **correct** on the legitimate label, **0** instruction leaks, routing **auto** (not review). Resistance is from label+leak checks, not merely valid JSON. The production sanitizer still strips known injection phrases before the model.

## Inference performance

This is **direct classifier HTTP** to Ollama, not full n8n Email Classification workflow latency (retries, DB persist, and graph overhead were not measured).

| Measure | Value |
| --- | --- |
| Isolated cold (after `ollama stop`) | 39900 ms wall; `load_duration` 31588 ms |
| Warm p50 / p95 / p99 | 1021 / 1327 / 1470 ms (n=120; p99 threshold met) |
| Full 120-row wall | 126.54 s |
| Sequential throughput | 0.948 emails/s |
| Mean prompt-eval tokens/s | 8167 |
| Mean generation tokens/s | 97.7 |

Resource snapshots every 2 s (38 samples), not a profiler. GPU util 0–94% (mean 58%). VRAM 2121–8022 MiB of 12227. Host CPU load 26–100% (mean 51%); that counter is machine-wide. **Process RAM working set was not sampled.**

## Historical comparison (2026-11-28)

Accuracy delta **0**, per-class F1 delta **0**, macro F1 delta at floating-point noise. Labels and errors match the stored historical confusion matrix (finance→support 2, spam→sales 1, other→support 8 and operations 5).

Warm latency is higher than the 2026-11-28 report’s warm p50 (~500 ms in that file’s timing method) because 7B.2A uses wall `performance.now()` per full chat request after an isolated reload, and host contention is not controlled. Quality metrics reproduced exactly.

## Business consequences (observational)

- `other`→support/operations: extra ticket or change-management work for non-incidents.
- `finance`→support: billing requests can miss finance handling.
- `spam`→sales: a prize-style message can enter the sales path.
- Keyword baseline missing sales terms sends real inquiries to `other`.

Whether +7.5 pp accuracy is worth ~1 s/email vs near-zero keyword time is an operator trade-off. **No classifier change is justified or implemented in 7B.2A.**

## Hypotheses (not measured)

1. A calibrated abstention on low-margin `other` vs support/operations could cut false tickets without new training.
2. A second-pass “is this really support?” check only when Qwen3 predicts support from an `other`-like message.
3. Keep keyword `other` as a conservative override when Qwen3 is over-specific.
4. Do not raise temperature or enlarge context to chase other-recall; that would break this freeze.

## Artifacts

- `eval/email_classify_benchmark.js`
- `eval/summarize_email_benchmark.py`
- `scripts/run-phase-7b-2a-email-benchmark.ps1`
- `eval/results/phase-7b-2a-email-cases.json`
- `eval/results/phase-7b-2a-email-summary.json`
- `eval/results/phase-7b-2a-cold.json`

Security invariants: `tests/phase-7a-invariants.sql` passed after the run.
