# Phase 7B.1 — Evaluation foundation

Resume from `24d204ae04f5b46961e4580f52fa51c28869b856`. Stopped before any full benchmark campaign. Live gate remained closed.

## Existing assets discovered

| Asset | Role | Gap |
| --- | --- | --- |
| `benchmarks/data/phase-2.3b-evaluation.jsonl` (120 rows, balanced 6 classes) | Independent email eval | Frozen; includes 6 injection, multilingual, long, empty-subject rows |
| `benchmarks/data/phase-2.3b-prompt-development.jsonl` (8 rows) | Prompt development | Must not enter scores |
| `benchmarks/results/phase-2.3b-benchmark.json` (2026-11-28) | Historical baseline vs qwen3:8b | Not a 7B.2 rerun |
| `benchmarks/phase-2.3b-benchmark.js` + `scripts/run-phase-2.3b-benchmark.ps1` | Existing LLM runner | Calls Ollama; reserved for 7B.2 |
| Invoice PDFs + `tests/fixtures/phase-4d*/manifest.json` | Ground-truth regression fixtures | Functional n, not a large eval population |
| Phase 5 SQL/native synthetic sales and support | Regression | Not independent labeled eval sets |
| Dashboard 6C.2 monitoring | Latency stage definitions and percentile policy | Observational; not a designed load test |
| Phase 5 live demonstration docs | Operational evidence | Out of independent eval; do not re-fetch Gmail |

## Implemented files

- `eval/datasets/catalog.json`
- `eval/datasets/sales-extraction-v1.jsonl` (6 synthetic rows)
- `eval/datasets/support-ticket-v1.jsonl` (6 synthetic rows)
- `eval/datasets/commercial-assumptions.example.json` (all values null)
- `eval/configs/suites.json`
- `eval/metrics.py`
- `eval/smoke.py`
- `docs/phase-7b-evaluation-methodology.md`
- `docs/phase-7b-roadmap.md`

## Environment (this host, 2026-12-03)

- CPU: AMD Ryzen 7 9800X3D, 8 cores / 16 threads
- RAM: 33,446,481,920 bytes (~31.2 GiB)
- GPU: NVIDIA GeForce RTX 5070, 12227 MiB, driver 616.92
- Model: `qwen3:8b`, Q4_K_M, 8.2B, digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`
- Request settings: `think=false`, `temperature=0`, `num_ctx=4096` (Compose `OLLAMA_CONTEXT_LENGTH=4096`, `OLLAMA_NUM_PARALLEL=1`)
- Model card context length 40960 is **not** used by NEXUS OPS requests

## Smoke test

`python eval/smoke.py` from the repository root. Result: `ok=true`, `eval/results/smoke/phase-7b-1-smoke.json`. It verifies catalog hashes/row counts, eval/dev ID separation, six injection rows, recomputes historical confusion-matrix F1, percentile sample-size nulls, and that empty commercial assumptions do not invent ROI. It does not call Ollama, Gmail, Telegram, or EspoCRM.

## Remaining limitations

- Sales/support labeled n=6 is insufficient for published accuracy.
- No 7B.2 model rerun yet.
- No measured manual-processing times.
- Invoice and CRM suites still need isolated execution harnesses.
- p99 needs ≥100 latency samples.

Recommended next step: [Phase 7B.2 in the roadmap](phase-7b-roadmap.md).
