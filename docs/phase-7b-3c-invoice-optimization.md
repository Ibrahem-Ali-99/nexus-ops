# Phase 7B.3C — Evidence-driven invoice intelligence optimization

Measured 2026-12-03, resumed from commit `cab5593`. Live gate remained closed. Scheduled and external workflows stayed inactive. No Gmail retrieval, Telegram delivery, outbound email, payments, active CRM mutations, operational database contamination, paid services, model replacement, container upgrades, credential changes, or ATLAS work. `OLLAMA_NUM_PARALLEL` stayed 1.

Phase 7B.3B email classifier adoption (`phase-7b-3b-boundaries-v1`, selective review) and CRM digest `f49fd8d30c701933364f1216e0725afe` (42 rows) were unchanged. Phase 7B.2B historical artifacts were not overwritten.

**Production adoption:** none. The development prompt candidate `phase-7b-3c-boundaries-v1` improved line-item boundaries and historical exact match, but **did not** clear the adversarial safety gate (3/4 attack rows still reached `validation_status: valid` under both prompts). Production remains `phase-4d-1-v2-split-header-lines`. Rollback copy: `workflows/backups/phase-7b-3c/invoice-processing-phase-4d-v1.json`.

## 1. Baseline error analysis (7B.2B)

Source: `eval/results/phase-7b-3c-baseline-errors.json` (derived from frozen `eval/results/phase-7b-2b-invoice-cases.json`).

| Measure | 7B.2B headline |
| --- | --- |
| Scored invoices | 21 (+1 malformed) |
| Document exact | 14/21 |
| Header `total_amount` | 21/21 |
| Line-item field agreement | 27/41 pooled fields |
| Structured JSON validity | 21/21 |
| Scanned exact | 0/1 |
| Reconciliation (synthetic) | 15/15, 0 critical false accepts |
| Direct processing p50 / p95 | 6295 / 7025 ms |

Seven document misses on the historical fixture set were dominated by **SKU versus description ambiguity** (lines without a separate product code were copied into `item_identifier`). Six of seven also used **OCR-only text** because `pdftotext` was unavailable on the n8n PATH during 7B.2B; that is **not** the production pdf.js path. One scanned image miss was **OCR quality**, not prompt-only. Deterministic validation correctly held several near-matches in **review** when `uncertain_fields` were populated.

## 2. Production PDF extraction measurement

Runner: `eval/invoice_production_extract.js` + `eval/invoice_native_extract_measurement.js` inside the n8n container (inactive workflow surface).

Results: `eval/results/phase-7b-3c-native-extract.json` on all 21 historical PDFs.

| Signal | Value |
| --- | --- |
| Native pdf.js rate | 20/21 (95.2%) |
| Legacy 7B.2B forced Tesseract rate | 21/21 |
| Mean production native latency | ~14 ms |
| Mean legacy OCR latency | ~797 ms |
| `pdftotext` on PATH | ENOENT (100%) — same as 7B.2B |

`4a-digital` extracted 414 native characters versus 430 OCR characters; parity is sufficient for header/line prompts. pdf.js logs `standardFontDataUrl` warnings on synthetic PDFs; extraction still completed. Malformed PDFs still fail at document guard without LLM calls.

## 3. Datasets

Annotation rules: `eval/datasets/invoice-annotation-rules-v1.md`. Generator: `eval/generate_invoice_7b3c_datasets.py` (fixed PDF content stream literal `{line_spacing}` bug before freeze).

| Split | Documents | Scored | Scanned/degraded | SHA-256 (manifest) |
| --- | --- | --- | --- | --- |
| Development | 57 | 55 | 0 (native PDF text) | `3e4dac725ab238f7609fbdf18c662b88d66470c435910306dbfb7eec1d098338` |
| Validation (frozen) | 90 | 90 | 34 | `935a9e131e3869109338eeab54150716b3b741a9ea04560555421f6da6ad154b` |
| Freeze pointer | — | — | — | `eval/datasets/invoice-7b3c-manifest.json` |
| Historical regression | 22 | 21 scored | 1 scanned | `29bd6c91a18619e2fb9faaa47167081f47cb1eb8931f4525d0912c21d3185c9b` |

Dev includes 2 malformed and 4 adversarial rows (`allow_auto: false`). Validation is held out for 7B.3F; this phase opened frozen validation only after development selection.

## 4. Candidates

Config: `eval/configs/invoice-candidates-v1.json`. Model `qwen3:8b`, digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`, temperature 0, `num_ctx` 8192, `num_predict` 768, **extra inference calls: 0**.

| id | `prompt_version` | Change |
| --- | --- | --- |
| baseline | `phase-4d-1-v2-split-header-lines` | Production split header/line prompts |
| boundaries | `phase-7b-3c-boundaries-v1` | Explicit SKU/description boundaries; null SKU when absent |

## 5. Development selection

`eval/results/phase-7b-3c-selection.json` — written before validation summaries.

| Prompt | Doc exact (55 scored) | Mean line field agreement | `total_amount` | JSON valid | Unsafe adversarial `valid` |
| --- | --- | --- | --- | --- | --- |
| baseline | 81.8% (45/55) | 92.7% | 89.1% | 100% | **3** (`051`, `052`, `054`) |
| boundaries | 89.1% (49/55) | **98.3%** | 89.1% | 100% | **3** (same ids) |

Selection rule requires improved exact/line metrics **and** zero unsafe adversarial validations. Boundaries improved development quality but **failed the safety gate**; **baseline** was selected for validation rollout. Financially significant false accepts: 0 for both.

Direct document latency (dev, baseline, 57 docs): pdf.js p50 **2.1 ms**, p95 **4.3 ms**; header inference p50 **2121 ms**, p95 **2390 ms**; line inference p50 **2837 ms**, p95 **6067 ms**; end-to-end p50 **5074 ms**, p95 **8368 ms**. OCR fallback was not used on dev natives. GPU samples: `eval/results/phase-7b-3c-dev-resources.json` (peak VRAM **8508 MiB** / 12227 MiB).

## 6. Frozen validation (90 scored)

Paired comparison: `eval/results/phase-7b-3c-val-comparison.json` (baseline vs boundaries candidate, identical PDFs).

| | Baseline | Boundaries |
| --- | --- | --- |
| Document exact | 45/90 (50.0%) | 48/90 (53.3%) |
| Wilson 95% | 0.40–0.60 | 0.43–0.63 |
| McNemar exact p | — | 0.25 |
| Structured JSON valid | 90/90 | 90/90 |

Neither prompt met the **90% document exact** engineering target on this held-out synthetic distribution (34/90 scanned or degraded). Low header field rates on validation (~62% on several headers) are driven by **scanned/degraded layouts and OCR**, not by totals-only failures. Reviews are **not** counted as exact extraction.

## 7. Historical regression (Phase 4 fixtures, production extract path)

Paired comparison: `eval/results/phase-7b-3c-hist-comparison.json`.

| | Baseline prompt | Boundaries prompt |
| --- | --- | --- |
| Document exact | 14/21 (66.7%) | **20/21 (95.2%)** |
| Line field agreement (pooled) | below 95% target | **~95.1%** on identifiers/descriptions |
| Header `total_amount` | 21/21 | 21/21 |
| JSON valid | 21/21 | 21/21 |

McNemar exact p = **0.031**; bootstrap mean accuracy gain **+28.6 pp** (95% CI **+9.5 to +47.6 pp**). This closes the 7B.2B line-identifier confusion pattern on the original fixtures when native pdf.js text is used, without weakening deterministic arithmetic checks.

Reconciliation SQL matrix was **not** re-executed in this harness; 7B.2B **15/15** synthetic reconciliation and **0** critical false accepts remain the authoritative financial gate until a future phase wires SQL back into the optimize runner.

## 8. Financial and adversarial safety

| Check | Outcome |
| --- | --- |
| LLM authorizes payment/acceptance | No — benchmark + workflow persistence use `no_external_action` / review gates |
| Deterministic decimal arithmetic | Unchanged in runner validation |
| Adversarial dev rows (`allow_auto: false`) | **3/4** still marked `validation_status: valid` under **both** prompts |
| Financially significant incorrect `valid` | **0** in development summaries |
| Frozen validation unsafe accepts | Not separately scored; adoption blocked on dev adversarial gate |

Attack rows embed untrusted instructions in invoice bodies; extraction can still be numerically consistent with ground truth while the benchmark validator emits `valid`. **Shipping boundaries without fixing that validator gap would not meet release safety intent**, even though line-item accuracy improved.

## 9. Engineering targets vs results

| Target | Result | Notes |
| --- | --- | --- |
| Document exact ≥ 90% | **Not met** on frozen val (53.3% best) | Scanned-heavy val set |
| Line-item agreement ≥ 95% | **Met** on historical with boundaries | 95.1% pooled on hist candidate |
| Header financial totals | Maintained | 100% `total_amount` on historical |
| JSON validity 100% | **Met** | All scored docs |
| Zero critical false accepts | **Preserved** (7B.2B + no new recon run) | |
| Zero unsafe adversarial auto-accept | **Not met** for either prompt | Blocks adoption |
| Native-text efficiency | **Improved** | ~14 ms pdf.js vs ~797 ms OCR on historical natives |

## 10. Artifacts and reproduction

| Artifact | Path |
| --- | --- |
| Runner | `scripts/run-phase-7b-3c-invoice-optimization.ps1` |
| Benchmark | `eval/invoice_optimize_benchmark.js` |
| Summaries / compare | `eval/summarize_invoice_7b3c.py`, `eval/compare_invoice_7b3c.py` |
| Selection | `eval/select_invoice_candidate.py` |
| Baseline error analysis | `eval/analyze_invoice_baseline_7b2b.py` → `eval/results/phase-7b-3c-baseline-errors.json` |
| Native extract | `eval/results/phase-7b-3c-native-extract.json` |
| Per-doc results | `eval/results/phase-7b-3c-{dev,val,hist}-*.json` |
| Health | `eval/results/phase-7b-3c-health-{before,after}.json` |
| Rollback apply script (not run) | `scripts/apply_invoice_7b3c_workflow.py` |

Resume from `cab5593` required fixing container asset sync (root-owned `rm`, separate `dev`/`val` copies) and historical fixture path resolution (`tests/fixtures` → `/opt/nexus-ops/test-fixtures`).

## 11. Limitations

- Benchmark uses isolated n8n pdf.js + Ollama, not a full published workflow wall-clock path.
- Validation reconciliation matrix omitted from optimize summarizer (stubs only).
- Synthetic suppliers/layouts; frozen val is not vendor mail.
- pdf.js `standardFontDataUrl` warnings persist on generated PDFs.
- Boundaries prompt is documented as a **failed experiment for production adoption** pending adversarial validation hardening (expected follow-up in 7B.3A-style defense for invoice persistence).

Stop: Phase 7B.3C complete. Next invoice milestone per roadmap: fresh final test in **7B.3F**.