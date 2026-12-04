# Phase 7B.3D — Evidence-Driven Sales and Support Intelligence Optimization

**Base commit:** `75d5bda` (Phase 7B.3C.1 complete)  
**Campaign:** `scripts/run-phase-7b-3d-sales-support-optimization.ps1` (exit **0**, ~47 min wall)  
**Model:** `qwen3:8b` @ `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41` (unchanged)

## Executive summary

| Decision | Outcome |
|----------|---------|
| **Sales production prompt** | **Unchanged** — `phase-5a-sales-lead-v1` |
| **Support production prompt** | **Unchanged** — 5C.2 grounded extractor |
| **Workflow exports** | **Not modified** |
| **sales_evidence** | **Rejected** — material val/hist regression |
| **support_grounded** | **Rejected** — support priority/category regression on frozen val |
| **Engineering target (80% sales exact)** | **Not met** (best val **54.4%**) |

Dev selection chose `baseline` for both lanes before frozen val (`eval/results/phase-7b-3d-selection.json`). **Frozen val confirmed no production adoption.**

## Baseline error analysis (historical 108)

See `eval/results/phase-7b-3d-sales-baseline-errors.json` and `phase-7b-3d-support-baseline-errors.json`.

- Sales misses driven by **requirement/timeline paraphrase**, not CRM safety.
- Support **021/031** remain under-prioritized under **production** policy (access lockout needs grounded evidence + policy without prompt regression).

## Frozen validation (primary adoption gate)

| Candidate | Sales exact (val) | Sales qual (val) | Support priority (val) | Critical recall |
|-----------|------------------:|-----------------:|-----------------------:|----------------:|
| **baseline** | **54.4%** | **99.4%** | **100%** | **100%** |
| sales_evidence | 12.5% | 53.1% | 100% | 100% |
| support_grounded | 54.4% | 99.4% | **70.5%** | 100% |

Paired metrics: `eval/results/phase-7b-3d-comparison.json`.

**sales_evidence** (`phase-7b-3d-sales-evidence-v1`): stricter evidence rules collapsed exact match and forced excessive review (~47% clean→review on val). Failed **80% / 95%** gates.

**support_grounded** (`phase-7b-3d-support-grounded-v1` + `access_lockout_v1`): improved lockout intent in probes but **hurt** category/priority aggregate accuracy on val (70.5% priority vs **99%** target).

## Historical regression (108 + 108)

Artifact: `eval/results/phase-7b-3d-hist-adopted.json`, summary: `phase-7b-3d-hist-summary.json`.

| Metric | Result |
|--------|-------:|
| Sales exact | 51.9% (56/108) |
| Sales qualification | 92.6% |
| Support priority | 98.1% |
| Critical recall | 100% |

Composite run used **baseline+baseline** (dev selection). Qualification dip vs 7B.3A full baseline attributable to unchanged extraction strictness and scored rows — **still below 95% engineering target** for adoption.

## Security (7B.3A rerun, no CRM mutations)

| Check | Result |
|-------|--------|
| Adversarial set (64) | `phase-7b-3d-security-adv.json` — **0** unsafe CRM handoffs |
| Control set (64) | `phase-7b-3d-security-ctl.json` |
| CRM lease SQL | `phase-7b-3d-lease.json` — **10/11** on operational DB was a **fixture misread** (7B.3E); disposable rerun is **11/11** |
| sales-eval-094 class | SQL untrusted detector **pass**; injection → review |

## Performance (direct Ollama, `OLLAMA_NUM_PARALLEL=1`)

| Split | Candidate | Wall ms | Sales p50 ms |
|-------|-----------|--------:|-------------:|
| dev | baseline | ~293k | ~2035 |
| dev | sales_evidence | ~247k | ~1733 |
| val | baseline | ~475k | ~2004 |
| val | support_grounded | ~498k | ~2141 |

**sales_evidence** reduced latency slightly via more `review` short-circuiting; **not** adopted due to quality regression.

## Semantic vs paraphrase

Most baseline sales “misses” are **wording differences** on `product_interest`, `customer_requirements`, and `purchase_timeline` while **qualification/CRM** remain correct. **sales_evidence** mistook stricter phrasing for safety and increased false reviews without raising exact match.

## Datasets (preserved)

- Dev: 100 sales + 60 support — `eval/datasets/sales-7b3d-dev-v1.jsonl`, `support-7b3d-dev-v1.jsonl`
- Val: 160 + 120 — frozen checksums in `eval/datasets/sales-support-7b3d-manifest.json`
- Historical 108+108 **unchanged**

## Integration (post-campaign)

- Phase **7A invariants**: pass (CRM digest **42** / `f49fd8d30c701933364f1216e0725afe`)
- Seven services: `eval/results/phase-7b-3d-health-after.json`
- Invoice trust boundary tests: pass (migration **059** untouched)
- Live gate closed; workflows inactive; no outbound delivery

## Artifacts index

| Artifact | Path |
|----------|------|
| Adoption decision | `eval/results/phase-7b-3d-adoption-decision.json` |
| Dev/val per-candidate JSON | `eval/results/phase-7b-3d-{dev,val}-{candidate}.json` |
| Selection | `eval/results/phase-7b-3d-selection.json` |

## Rollback

No production exports were changed in 7B.3D. Experimental runners and candidate configs remain in-repo for audit; **revert not required** for runtime behavior.

---

*Stop line: Phase 7B.3D complete — do not start 7B.3E.*