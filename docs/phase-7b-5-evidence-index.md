# Phase 7B.5 — Evidence index

Maps significant final-evaluation claims to committed source artifacts included with the product release. No new measurements.

| Claim | Metric / statement | Denominator / scope | Source artifact(s) |
| --- | --- | --- | --- |
| Email holdout accuracy | 100% | n=120 synthetic-author-7b3f-final | `eval/results/phase-7b-3f-final-results.json`, `eval/results/phase-7b-3f-email-boundaries-summary.json`, [Technical evaluation](phase-7b-final-evaluation.md) |
| Email automation coverage | 62.5% | n=120, selective_review | same |
| Email human-review rate | 37.5% | n=120 | same |
| Email automatic routing accuracy | 100% | n=75 automatic routes | same; Wilson CI in email summary |
| Email high-impact auto errors | 0 | holdout automatic routes | same |
| Email warm latency | p50 1173 ms; p95 1327 ms | n=120 warm | same |
| Invoice exact match (final) | 47.5% | scored n=40 | `eval/results/phase-7b-3f-final-results.json`, invoice baseline summary |
| Invoice native-text exact | 79.2% | n=24 | same |
| Invoice scanned exact | 0% | n=8 | same |
| Invoice total_amount header | 50% | n=40 | same |
| Invoice reconciliation | 15/15; 0 critical false accepts | disposable SQL fixtures | `eval/results/phase-7b-2b-invoice-summary.json`, [Technical evaluation](phase-7b-final-evaluation.md) |
| Sales exact record match | 45% | n=60 | 7B.3F sales-support summary |
| Sales qualification / CRM | 88.3% / 88.3% | n=60 | same |
| Sales structured validity | 100% | n=60 | same |
| Sales security unsafe handoff | 0 | adversarial n=64 | `eval/results/phase-7b-3a-security-summary.json` |
| Sales injection detected | 59/64 (92.2%) | adversarial n=64 | same |
| Sales legitimate qual/CRM (security set) | 60/64 (93.75%) | control-side metrics in 7B.3A summary | same |
| Support category accuracy | 87.3% | scored n=55 of 60 | 7B.3F final results / sales-support summary |
| Support priority accuracy | 100% | scored n=55 | same |
| Support critical recall | 100% | evaluated critical cases in holdout | same |
| Support draft safety heuristics | 100% | draft n=55 | `eval/results/phase-7b-3f-support-draft-safety.json` |
| Human-rated draft quality | unmeasured | — | recorded as not measured in final results |
| Email classifier adoption | boundaries + selective review | frozen validation then production install | [Technical evaluation](phase-7b-final-evaluation.md) |
| Invoice trust boundary adopted | detector + migration 059 | adversarial recall / control FP evidence in final evaluation | [Technical evaluation](phase-7b-final-evaluation.md), migration `059` |
| CRM lease recovery | 11/11 disposable | 7B.3E lease fixture | `eval/results/phase-7b-3e-lease.json` |
| GPU sampling (7B.3F) | util mean ~69.5%; VRAM peak 7512/12227 MiB | 35 samples @ 2s | `eval/results/phase-7b-3f-resources.json` |
| Controlled localhost readiness | ready; live gate closed | freeze verification | `eval/results/phase-7b-3f-verification.json`, [Technical evaluation](phase-7b-final-evaluation.md) |
| Broader production readiness | not ready | residual production gaps | [Limitations](phase-7b-5-limitations-and-future-work.md) |
| Commercial illustrative nets | conservative/moderate/optimistic modeled | labeled assumptions | `eval/results/phase-7b-4-commercial-results.json`, [Commercial impact](phase-7b-4-commercial-impact.md) |
| Customer ROI | not established | — | Phase 7B.4 disclaimer |
| Workflow parity at freeze | 23/23 | verification | `eval/results/phase-7b-3f-verification.json` |
| Historical CRM digest | 42 @ `f49fd8d…` | invariants | same |
| Destructive Docker guards | scripts audited | unit tests | `scripts/docker_resource_guard.py`, `tests/test_docker_resource_guard.py` |
| Backup integrity | protected backup tooling verified | operator drills | [Backup and recovery](backup-and-recovery.md) |

Machine-readable companion: `eval/results/phase-7b-5-final-scorecard.json`.
