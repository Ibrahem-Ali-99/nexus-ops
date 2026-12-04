# Phase 7B.4 — Commercial Impact and ROI Assessment

**Resume from:** `7e4acae` (Phase 7B.3F bounded final validation)  
**Status:** Complete — commercial analysis and documentation only. Production implementation remains frozen.

## Non-negotiable safety compliance

This milestone performed **no** Docker operations, database writes, workflow/prompt/model/credential/MCP changes, inference campaigns, external workflow activation, Gmail/Telegram/outbound email/CRM mutations, or ATLAS modifications. Analysis uses committed evaluation artifacts and documentation only.

## Product positioning

NEXUS OPS is a **self-hosted, human-supervised business operations automation platform** combining local AI, n8n orchestration, deterministic business rules, CRM integration, and auditable approval workflows.

| Class | Current state |
| --- | --- |
| Demonstrated capabilities | Local qwen3:8b inference; email classification with selective review; invoice extraction with trust-boundary review routing; sales qualification/CRM decision assistance; support category/priority + draft assistance; dashboard review surfaces; disposable-DB reliability fixtures; controlled localhost demo posture with live gate closed |
| Human-assisted capabilities | Invoice financial verification; sales field correction; support draft review before send; selective email human review; CRM sync under lease/approval controls |
| Known accuracy limitations | Invoice scanned exact match 0% on 7B.3F scored scanned bucket; sales strict exact match 45% (n=60); support category 87.3% on scored subset; email 100% on synthetic holdout is **not** a production mailbox claim |
| Controlled localhost demonstration readiness | Ready under Phase 7A/7B.3E sign-off constraints (gate closed; scheduled external workflows inactive) |
| Broader production deployment restrictions | Residual image advisories, loopback binds, OAuth scope confirmation gaps, EspoCRM uncertain-write recovery not proven over HTTP, hosting/failover/signing not closed |

**Do not claim:** guaranteed savings; fully autonomous financial processing; production-grade availability; universal injection resistance; proven customer ROI.

## Evidence versus models (separation rule)

| Layer | Meaning |
| --- | --- |
| Measured evidence | Technical metrics from frozen eval artifacts (accuracy, coverage, latency, GPU samples, reliability fixtures) |
| Illustrative scenarios | Labeled planning assumptions for volumes, minutes, payroll, hardware, overhead |
| Unmeasured | Null inputs (especially operator handling times and electricity wattage) |

Manual handling times and host wattage were **not** measured. Illustrative scenarios are explicitly labeled and are **not** observed savings.

## Consolidated measured evidence

Primary pack: `eval/commercial/evidence/measured-evidence-7b3f.json`  
Final index: `eval/results/phase-7b-3f-final-results.json`  
Scorecard (directional historical val only): `eval/results/phase-7b-3f-scorecard.json`

Datasets are **not** merged into one evaluation. Holdout provenance is `synthetic-author-7b3f-final`.

### Email classification and routing (7B.3F, n=120)

| Metric | Value | Denominator |
| --- | ---: | --- |
| Label accuracy | 100% | 120 |
| Macro F1 (model threshold) | 1.0 | 120 |
| Automation coverage (`selective_review`) | 62.5% | 120 |
| Human review rate | 37.5% | 120 |
| Accuracy among automatic routes | 100% (95% CI 95.1–100%) | 75 |
| Incorrect automatic routing rate | 0% | auto routes |
| Warm p50 / p95 | 1173 / 1327 ms | 120 |
| Approx sequential throughput | ~0.83 items/s | campaign |

Limitation: author-simple synthetic holdout.

### Invoice extraction (7B.3F, scored n=40)

| Metric | Value | Denominator |
| --- | ---: | --- |
| Document exact match | 47.5% (95% CI 32.9–62.5%) | 40 |
| Structured JSON validity | 97.5% | 40 |
| Header `total_amount` accuracy | 50.0% | 40 |
| Native-text exact | 79.2% | 24 |
| Scanned exact | 0% | 8 |

**Commercial rule:** exact document match ≠ safe autonomous invoice processing. Human verification remains in the cost model.

### Sales (7B.3F, n=60)

| Metric | Value |
| --- | ---: |
| Strict exact record match | 45.0% (27/60) |
| Qualification decision accuracy | 88.3% |
| CRM decision accuracy | 88.3% |
| Structured validity | 100% |

### Support (7B.3F, category/priority scored n=55 of 60)

| Metric | Value |
| --- | ---: |
| Category accuracy | 87.3% |
| Priority accuracy | 100% |
| Critical incident recall | 100% |
| Under-prioritization rate | 0% |
| Automated draft safety heuristics | 100% pass (55 drafts; not human qualitative review) |

### Latency, throughput, GPU, architecture

- Local model: `qwen3:8b` digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`, `OLLAMA_NUM_PARALLEL=1`
- 7B.3F partial GPU sampling: mean util ~69.5%, VRAM peak 7512 / 12227 MiB (`eval/results/phase-7b-3f-resources.json`)
- 7B.2D isolated system benchmark: throughput does not scale with concurrency under single inference slot; sustainable email rate roughly 50–63 classifications/min when warm (`docs/phase-7b-2d-system-benchmark.md`)
- Paid AI API cost for this architecture: **$0**; total operating cost is **not** zero

### Recovery and reliability (committed evidence, not re-run here)

- 7B.3E lease recovery matrix 11/11 on disposable DB fixtures
- Incident recovery closure and integration sign-off (`33c657c`, `6f2e103`)
- 7B.2D disposable duplicate intake retained accepted mail; simulated CRM 504 did not mark false success
- Broader production HTTP uncertain-write recovery and host failover remain restricted

## Commercial value models

Standalone calculator: `eval/commercial/run_calculator.py`  
Core formulas: `eval/commercial/calculator.py` (`FORMULAS`)

Lane models (downstream minutes **exclude** email triage to avoid double-counting):

### A. Email triage

\[
H^{man}_e = V_e \cdot T^{man}_e / 60
\]
\[
T^{ast}_e = C_{auto}\cdot T^{auto}_e + R_{rev}\cdot T^{rev}_e + R_{err}\cdot T^{rem}_e
\]
\[
H^{ast}_e = V_e \cdot T^{ast}_e / 60,\quad H^{save}_e = H^{man}_e - H^{ast}_e
\]

### B. Invoice processing

\[
T^{ast}_i = S_{nat}\cdot T^{nat}_i + S_{scan}\cdot T^{scan}_i + T^{ver}_i + R_{corr}\cdot T^{corr}_i + T^{recon}_i
\]

Verification time is always modeled. Exact-match rate is **not** used as an autonomous-processing fraction.

### C. Sales operations

\[
T^{ast}_s = T^{assist}_s + R_{corr}\cdot T^{corr}_s
\]

### D. Support

\[
T^{ast}_t = T^{cat}_t + T^{draft}_t + T^{review}_t
\]

### Cost and ROI

\[
Opex = E_{cost} + Hardware_{monthly} + Hosting + Other + API_{paid} + (Maint+QA+Remediation+Backup)\cdot W
\]
\[
Gross = H^{save}\cdot W,\quad Net_{month} = Gross - Opex,\quad Net_{year} = 12\cdot Net_{month}
\]
\[
ROI_{setup} = (Net_{year} - Setup) / Setup,\quad Payback_{months} = Setup / Net_{month}\ (Net_{month}>0)
\]
\[
Cost/txn = Opex / V_{total}
\]

Break-even volume assumes linear savings per transaction with opex treated as fixed for the solve.

Electricity uses measured/assumed kWh or \(P_{active}H_{active}+P_{idle}H_{idle}\). **Wattage was not measured on this host; illustrative scenarios leave kWh null** so electricity is excluded rather than invented. `API_paid = 0` for local inference.

## Scenario configuration files

| File | Role |
| --- | --- |
| `eval/commercial/scenarios/unmeasured.template.json` | Operator template; null commercial times/costs |
| `eval/commercial/scenarios/conservative.illustrative.json` | Conservative labeled assumptions |
| `eval/commercial/scenarios/moderate.illustrative.json` | Moderate; reuses measured 7B.3F coverage 62.5% / review 37.5% |
| `eval/commercial/scenarios/optimistic.illustrative.json` | Optimistic labeled assumptions |

Sensitivity axes (illustrative scenarios): automation coverage, review minutes, labor rate, transaction volume scale.

## Illustrative scenario results

Generated by:

```powershell
py -3 eval/commercial/run_calculator.py --all --out eval/results/phase-7b-4-commercial-results.json
```

Machine-readable output: `eval/results/phase-7b-4-commercial-results.json`.

Summary table (illustrative modeled estimates only; currency USD). Rounded for readability; `eval/results/phase-7b-4-commercial-results.json` is authoritative:

| Scenario | Hours saved / mo | Gross labor / mo | Recurring opex / mo | Net / mo | Annual net | Setup payback (mo) | ROI on setup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Unmeasured template | null | null | null | null | null | null | null |
| Conservative | 50.5 | 1,767 | 549 | 1,218 | 14,617 | 4.5 | 1.66 |
| Moderate | 208.8 | 9,394 | 582 | 8,812 | 105,742 | 0.53 | 21.5 |
| Optimistic | 576.7 | 31,717 | 546 | 31,171 | 374,052 | 0.13 | 92.5 |

These figures are **not** measured operator savings and **not** proven customer ROI. Electricity wattage remains unmeasured (excluded). Values change if scenario assumptions change.

## Manual time-study protocol

Protocol: `docs/phase-7b-4-manual-time-study.md`  
Template: `eval/commercial/templates/manual-time-study-template.csv`

**No operator time study was conducted in Phase 7B.4.**

## Automated tests

```powershell
py -3 -m unittest tests.phase-7b-4-commercial-calculator
```

Coverage includes: null-safe unmeasured template; electricity not invented; email lane closed-form math; invoice verification semantics; combined-mode double-count guard; sensitivity axes; legacy `commercial_model` null safety.

## Concise evidence-backed value proposition

NEXUS OPS can reduce repetitive triage and preparation work in email routing, invoice handling, sales qualification/CRM prep, and support intake **under human supervision**, using **local** inference (no paid AI API dependency in the current architecture) with auditable review paths. Measured synthetic holdouts show strong selective-review email routing behavior on the 7B.3F set, useful sales/support decision assistance with residual field errors, and invoice assistance that still requires verification—especially for scans. Commercial ROI depends on operator-measured handling times, volumes, and loaded labor rates; illustrative scenarios exist only for planning sensitivity, not as customer guarantees.

## Deliverables

| Deliverable | Path |
| --- | --- |
| Commercial impact report | `docs/phase-7b-4-commercial-impact.md` |
| Calculator | `eval/commercial/calculator.py`, `eval/commercial/run_calculator.py` |
| Scenarios | `eval/commercial/scenarios/*.json` |
| Evidence pack | `eval/commercial/evidence/measured-evidence-7b3f.json` |
| Tests | `tests/phase-7b-4-commercial-calculator.py` |
| Time-study protocol + template | `docs/phase-7b-4-manual-time-study.md`, `eval/commercial/templates/manual-time-study-template.csv` |
| Machine-readable results | `eval/results/phase-7b-4-commercial-results.json` |

## Explicit stop

Phase 7B.4 ends here. Deployment changes and public publication require separate owner authorization.
