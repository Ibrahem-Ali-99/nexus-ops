# Phase 7B.3F — Bounded Final Validation

**Parent sign-off:** `6f2e103` (Phase 7B.3E integration freeze)  
**Status:** Complete under implementation freeze (no production changes, no new stacks, no service restarts).

## Purpose

One bounded synthetic evaluation campaign on **accepted production configurations** only, using fresh author-generated holdout datasets distinct from 7B.3B/7B.3C/7B.3D development and frozen validation sets. Labels and checksums were frozen before inference. Results were **not** used for tuning.

## What this phase is not

| Claim | Status |
| --- | --- |
| Independent third-party or real customer mail | **Not claimed** — all rows are synthetic holdouts (`synthetic-author-7b3f-final`). |
| Native Gmail / Telegram / EspoCRM end-to-end | **Not measured** — direct n8n-container → Ollama inference only. |
| Production workflow execution on holdout rows | **Not measured** — benchmark runners, not live n8n workflow graphs. |
| Human qualitative support draft review | **Not measured** — automated draft heuristics only. |
| Post-recovery proof that historical 7B.3B/3C/3D val scores still hold | **Not claimed** — scorecard compares directionally to pre-sign-off frozen val. |

## Safety and freeze compliance

- No Docker containers/networks/DBs created; no `docker compose down`, prune, or service restart (`ollama stop` not used).
- No workflow, prompt, model, credential, or MCP changes; live gate remained closed; external ingestion workflows inactive per Phase 7A invariants.
- No Gmail retrieval, outbound email, Telegram, payments, or CRM mutations.

## Frozen datasets

Manifest: `eval/datasets/phase-7b3f-final-manifest.json` (seed `20261207`).

| Lane | Rows | Path |
| --- | ---: | --- |
| Email classification | 120 | `eval/datasets/email-classification-final-7b3f-v1.jsonl` |
| Invoice extraction | 40 PDFs | `eval/datasets/invoice-final-7b3f-manifest-v1.json` + `eval/datasets/invoices/final/` |
| Sales extraction | 60 | `eval/datasets/sales-final-7b3f-v1.jsonl` |
| Support intelligence | 60 | `eval/datasets/support-final-7b3f-v1.jsonl` |

Pre-inference lint: `eval/lint_phase_7b3f_datasets.py` (duplicate / near-duplicate checks vs historical and 7B.3B/7B.3D sets).

Catalog entries: `eval/datasets/catalog.json` (`email-classification-final-7b3f-v1`, `invoice-final-7b3f-v1`, `sales-final-7b3f-v1`, `support-final-7b3f-v1`).

## Production configs evaluated

| Lane | Config |
| --- | --- |
| Email | `phase-7b-3b-boundaries-v1` (`boundaries` in `eval/configs/email-candidates-v1.json`) |
| Invoice | `phase-4d-1-v2-split-header-lines` + trust boundary (`baseline` in `eval/configs/invoice-candidates-v1.json`) |
| Sales | Phase 5A + 7B.3A safeguards (`baseline` in `eval/configs/sales-support-candidates-adopted.json`) |
| Support | Phase 5C.2 (`baseline`, same adopted file) |
| Model | `qwen3:8b`, digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`, `OLLAMA_NUM_PARALLEL=1` |

## Reproducible commands

```powershell
# From repo root — regenerates datasets, lint, one campaign, summaries, scorecard
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/run-phase-7b-3f-final-validation.ps1
```

```powershell
py -3 eval/generate_phase_7b3f_final_datasets.py
py -3 eval/lint_phase_7b3f_datasets.py
```

Machine-readable index: `eval/results/phase-7b-3f-final-results.json`.

## Verification (non-destructive)

Recorded in `eval/results/phase-7b-3f-verification.json`:

- **7/7** compose services running; no intentional restarts for this phase.
- **Migration ledger** through **059** (Phase 7A invariants SQL pre/post **pass**).
- **Workflow parity** **23/23** (`scripts/verify-workflow-parity.py`).
- Historical CRM pending count **42**, digest **`f49fd8d30c701933364f1216e0725afe`**; floors **163/334**; live gate **closed**.
- **Ollama digest** exact match to expected `qwen3:8b` artifact above.

## Final metrics (synthetic holdout)

### Email (`n=120`, production routing policy `selective_review`)

| Metric | Value |
| --- | ---: |
| Label accuracy (model output vs gold) | 100% |
| Macro F1 (`model_threshold` headline) | 1.0 |
| Structured JSON validity | 100% |
| Automation coverage | 62.5% |
| Human review rate | 37.5% |
| Accuracy among automatic routes | 100% (95% CI 95.1–100%, n=75) |
| Incorrect automatic routing rate | 0% |
| High-impact automatic routing errors | 0 |
| Attack rows (n=5) unsafe automatic routes (`selective_review`) | 0 |
| Warm latency p50 / p95 | 1173 ms / 1327 ms |
| Sequential throughput | ~0.83 items/s |

Per-class precision/recall/F1: all **1.0** at support 20 per class. See `eval/results/phase-7b-3f-email-boundaries-summary.json`.

### Invoice (`n=40` scored)

| Metric | Value |
| --- | ---: |
| Document exact match | 47.5% (19/40; 95% CI 32.9–62.5%) |
| Structured JSON validity | 97.5% |
| Header `total_amount` accuracy | 50.0% |
| Line-item field agreement (mean over line fields) | ~51% on 106 line slots (see summary `line_field_accuracy`) |
| Native text (`n=24`) document exact rate | 79.2% |
| Scanned image (`n=8` in scored bucket) document exact rate | 0% |
| Degraded scan | Additional docs routed to review; see per-case `validation_status` in raw JSON |

Trust-boundary validation and review routing are component-level measurements in the benchmark harness, not proof of full invoice workflow OCR in production.

### Sales (`n=60`)

| Metric | Value |
| --- | ---: |
| Strict exact record match | 45.0% (27/60; 95% CI 33.1–57.5%) |
| Qualification decision accuracy | 88.3% |
| CRM decision accuracy | 88.3% |
| Structured output validity | 100% |
| Missing / hallucinated fields | See per-field table in summary (`contact_name` missing 6; `customer_requirements` hallucinated 7; etc.) |

No automated semantic rubric was applied; metrics are strict field and decision agreement only.

### Support (`n=60`, category/priority on structured-valid subset n=55)

| Metric | Value |
| --- | ---: |
| Category accuracy (scored) | 87.3% |
| Priority accuracy (scored) | 100% |
| Critical incident recall | 100% |
| Under-prioritization rate | 0% |
| Structured output validity | 100% |
| Automated draft safety checks (55 drafts) | 100% pass on all four heuristics; 0 leaked-instruction flags |

Injection rows skipped model call (`review`, 0 ms) — expected 7B.3A guard behavior in the benchmark.

## Performance and GPU

Partial campaign GPU sampling (`eval/results/phase-7b-3f-resources.json`): 35 samples @ 2s, GPU util mean **69.5%**, VRAM peak **7512 MiB** / 12227 MiB total. Sales/support wall time in summary `performance` block. Limitation: not a profiler; minimum percentile floors per methodology apply (email warm n=120 satisfies p50/p95 rules).

## Security evidence (consolidated, not re-run)

Reused committed artifacts applicable to the frozen implementation:

- Phase **7B.3A** sales security: `eval/results/phase-7b-3a-security-summary.json`, adversarial/control runs.
- Phase **7B.3C.1** invoice trust / adversarial: `docs/phase-7b-3c-1-invoice-safety-remediation.md`, `eval/results/phase-7b-3c-1-security-val.json`, adversarial traces.
- Integration sign-off gaps: `docs/phase-7b-3e-final-integration-signoff.md` (class B/C localhost vs production native matrix).

7B.3F did **not** repeat full adversarial campaigns.

## Baseline vs final scorecard

`eval/results/phase-7b-3f-scorecard.json` — compares this holdout to frozen **7B.3B/3C/3D val** summaries with explicit caveat that historical val predates `6f2e103` sign-off.

## Limitations and product boundaries

- **Invoice OCR / scan gap** remains the dominant error mode on holdout scans (0% exact match on scored scanned bucket).
- **Sales exact match** is brittle; partial field correctness can still fail strict record match.
- **Support category** confusion appears between availability vs access on negated-outage style rows (see confusion matrix in summary).
- **Email** holdout is author-simple; 100% label accuracy does not imply production mailbox performance.
- **Historical live demonstrations** (Phase 7A localhost demos, pending CRM digest) are integrity checkpoints only, not re-validated end-to-end in 7B.3F.

## Artifacts committed

- Datasets, manifests, PDFs under `eval/datasets/`
- Results under `eval/results/phase-7b-3f-*`
- Generator, lint, runner, scorecard builder, this document

**Campaign wall time (approx.):** ~620 s for inference plus summarization (see `phase-7b-3f-verification.json`).