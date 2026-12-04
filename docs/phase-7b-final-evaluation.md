# Phase 7B — Final Technical Evaluation and Product Assessment

**Resume from:** `9cce4db` (Phase 7B.4 commercial assessment)  
**Status:** Documentation-only consolidation. Implementation remains frozen.  
**Companion artifacts:** [executive summary](phase-7b-5-executive-summary.md) · [evidence index](phase-7b-5-evidence-index.md) · [limitations register](phase-7b-5-limitations-and-future-work.md) · `eval/results/phase-7b-5-final-scorecard.json`

## 1. Executive summary

Phase 7B evaluated and, where evidence justified, hardened a self-hosted NEXUS OPS stack that uses local AI for structured extraction and classification, n8n for orchestration, PostgreSQL for deterministic authorization, and human approval for consequential actions.

Final synthetic holdout results (Phase 7B.3F) on frozen production configurations show strong selective-review email routing on that holdout, useful sales/support decision assistance with residual field brittleness, and invoice extraction that still requires human verification—especially for scans. Deterministic invoice reconciliation remained correct on its separate 15-case matrix (0 critical false accepts). Security remediations closed evaluated sales injection handoff and CRM lease gaps and added invoice trust-boundary controls without adopting extraction prompts that failed frozen safety or validation gates.

Controlled localhost demonstration readiness is retained with the live gate closed. Broader production deployment is not claimed. Commercial ROI is modeled illustratively only; operator time and electricity were not measured.

## 2. Business problem and intended users

**Problem.** Small operations teams spend disproportionate time triaging inbound email, keying invoices, qualifying sales inquiries into CRM, and classifying support work—while needing auditable controls around money and customer data.

**Intended users.** Operators and reviewers who supervise automated suggestions; finance staff verifying invoices; sales ops confirming CRM readiness; support leads prioritizing incidents; administrators maintaining a local Compose stack.

**Product framing.** Human-supervised automation assistance, not unsupervised end-to-end autonomy.

## 3. System architecture

```
Inbound / fixtures → n8n workflows → local Ollama (qwen3:8b)
                              ↓
                    structured AI proposals
                              ↓
              deterministic PostgreSQL rules & leases
                              ↓
                 human approval / review queues
                              ↓
            CRM / notifications (gated; often inactive)
```

Compose services (localhost binds): PostgreSQL, n8n, Ollama, dashboard, EspoCRM (+ db/daemon). Live gate closed; scheduled Gmail/Telegram/CRM/SLA/monitoring workflows unpublished for demonstration posture.

### Probabilistic AI versus deterministic authorization

| Layer | Role | Examples |
| --- | --- | --- |
| Probabilistic AI | Propose labels, fields, drafts | Email class, invoice JSON, sales fields, support category/priority/draft |
| Deterministic rules | Authorize or block business state | Schema/arithmetic validation, PO/GR reconciliation, trust-boundary forced review, CRM lease/claim, privilege SQL, floors/gates |
| Human approval | Consequential decisions | Invoice approve/review, selective email review, draft send readiness |

AI exact match never authorizes payment, ledger post, or CRM write by itself. `validation_status=valid` means schema/arithmetic consistency under policy—not payment permission. Injection or trust hits force review and clear financial/approval eligibility flags.

## 4. Technology stack

| Component | Choice (frozen) |
| --- | --- |
| Orchestration | n8n workflow exports (parity 23/23 at verification) |
| Inference | Ollama `qwen3:8b` digest `sha256:500a1f067a9f…b8b41`, `OLLAMA_NUM_PARALLEL=1` |
| Data plane | PostgreSQL (`nexus_ops`, migrations through 059) |
| CRM | EspoCRM (writes gated; live campaigns avoided in 7B) |
| Operator UI | Dashboard (read/privilege-scoped operations) |
| Eval harness | `eval/` runners, frozen datasets, disposable SQL where used |

Paid AI API cost for this architecture is zero; operating cost is not zero.

## 5. Email intelligence

**Production config:** `phase-7b-3b-boundaries-v1` + `selective_review`.

**Final holdout (7B.3F, n=120):** label accuracy 100%; automation coverage 62.5%; human-review rate 37.5%; accuracy among 75 automatic routes 100%; high-impact automatic routing errors 0; warm p50/p95 1173/1327 ms.

**Interpretation.** Selective review trades coverage for safer automatic routes on this synthetic set. Results are not a production mailbox SLA. Historical regression and frozen validation that justified adoption are separate datasets (see §12 and evidence index).

## 6. Invoice extraction and financial reconciliation

**Production extraction prompt:** `phase-4d-1-v2-split-header-lines`  
**Safety:** Phase 7B.3C.1 trust boundary (detector + migration 059); boundaries extraction candidate **rejected**.

**Final extraction holdout (7B.3F, scored n=40):**

| Metric | Value |
| --- | ---: |
| Document exact match | 47.5% |
| Native-text exact (n=24) | 79.2% |
| Scanned exact (n=8) | 0% |
| Header total_amount agreement | 50% |
| Structured JSON validity | 97.5% |

**Deterministic reconciliation (7B.2B, separate matrix):** 15/15 correct; 0 critical false accepts; no payment. PostgreSQL matcher overrides unsafe AI totals.

**Separation rule.** Extraction quality ≠ reconciliation correctness. Commercial and safety models always retain human verification for financial documents.

## 7. Sales and CRM automation

**Production:** Phase 5A sales lead prompt + 7B.3A untrusted-text / persist / claim gates.

**Final holdout (7B.3F, n=60):** strict exact record match 45%; qualification 88.3%; CRM decision 88.3%; structured validity 100%.

**Security set (7B.3A, adversarial n=64, own denominator):** unsafe automatic CRM handoff 0; attack escalation to qualified 0; injection detected 59/64; legitimate qualification/CRM accuracy 60/64 (93.75%) on that summary’s legitimate metrics.

Most exact-match misses are paraphrase-sensitive fields while decision accuracy remains higher. Live EspoCRM write campaigns were not part of final holdout evaluation.

## 8. Customer support intelligence

**Production:** Phase 5C.2 grounded extractor (unchanged after 7B.3D rejection of `support_grounded`).

**Final holdout:** category 87.3% and priority 100% on scored n=55 of 60; critical incident recall 100%; under-prioritization 0% on that scored set; automated draft safety heuristics 100% on 55 drafts.

**Unmeasured:** human-rated draft quality.

## 9. Human approval and auditability

- Selective email review and unsupported/mixed-evidence holds
- Invoice approval requests with injection blocking approve paths
- CRM sync leases, scoped claims, and review routing
- Notification outbox pending states without live dispatch in eval
- Dashboard workspace and audit surfaces under privilege tests
- Historical CRM pending digest and email/CRM floors enforced by Phase 7A invariants

## 10. Operations dashboard

Dashboard provides overview and workspace views for email, invoice, sale, ticket, review, monitoring, and audit. Privilege and smoke evidence from Phase 6A/6C and post-recovery checks support operator supervision. It is not a substitute for native external delivery proof.

## 11. AI evaluation methodology

Evaluation methodology (see also [Performance evaluation](evaluation.md)): frozen datasets and checksums, separated development vs validation vs final holdout, Wilson intervals, percentile sample-size nulls, no mixing of live mailbox provenance into synthetic tables, null commercial inputs stay null.

Phase 7B.3F used fresh author-generated holdouts distinct from 7B.3B/3C/3D sets; labels frozen before inference; results not used for tuning.

## 12. Baseline versus final performance

Do not merge rows across tables.

| Lane | Historical / frozen-val snapshot | Final 7B.3F holdout |
| --- | --- | --- |
| Email (boundaries selective) | Val n=240: accuracy ~99.6%, coverage 97.5% | n=120: accuracy 100%, coverage 62.5% |
| Invoice exact | 7B.3C hist/val directional; production prompt retained | n=40: 47.5% overall; scanned 0% |
| Sales exact / qual | 7B.3D val baseline exact 54.4%, qual 99.4% | n=60: exact 45%, qual 88.3% |
| Support priority | 7B.3D val baseline 100% | scored n=55: 100% |

Coverage and accuracy differ by dataset difficulty and class mix; scorecard caveats in `eval/results/phase-7b-3f-scorecard.json` apply (historical val predates recovery sign-off at `6f2e103`).

## 13. Optimization decisions (honest record)

| Decision | Outcome | Why |
| --- | --- | --- |
| Email `phase-7b-3b-boundaries-v1` + selective review | **Adopted** | Frozen val/hist gains; unsafe automatic routes 0 on security val set |
| Sales 7B.3A untrusted-text + CRM lease reclaim | **Adopted** | Closed release-blocking injection/lease gaps |
| Invoice trust boundary 7B.3C.1 | **Adopted** | Contained adversarial financial eligibility without changing extraction prompt |
| Invoice `phase-7b-3c-boundaries-v1` | **Rejected** | Extraction improved; adversarial auto-accept safety failed |
| Sales `phase-7b-3d-sales-evidence-v1` | **Rejected** | Frozen val exact match collapsed (12.5%); excessive review |
| Support `phase-7b-3d-support-grounded-v1` | **Rejected** | Frozen val priority fell to 70.5% despite lockout probe intent |

Frozen validation prevented shipping development-attractive prompts that failed independent gates. Production retained `phase-4d-1-v2-split-header-lines`, `phase-5a-sales-lead-v1`, and 5C.2 support extraction.

## 14. Security and reliability

| Area | Evidence summary |
| --- | --- |
| DB privilege boundaries | Phase 7A invariants; scoped CRM claims; app role cannot call global batch |
| Prompt-injection safeguards | Email inspector + review; sales 7B.3A; invoice 7B.3C.1 (heuristic) |
| CRM lease recovery | Disposable 11/11; PostgreSQL reclaim/backoff remediated |
| Approval concurrency | Phase 3D / business integration SQL |
| Duplicate prevention | 7B.2D disposable duplicate intake retained one accepted row |
| Backup / restore | R5/R6 closure; protected backup checksums; disposable restore operator-confirmed |
| Destructive-command safeguards | `docker_resource_guard.py` + negative tests; no `down -v` in scripts audit |

Residual: HTTP uncertain-write recovery on live EspoCRM not proven; injection not universal; image advisories and OAuth scope confirmation remain production blockers.

## 15. Commercial assessment

Phase 7B.4 delivered a standalone calculator (`eval/commercial/`), labeled scenarios, and `eval/results/phase-7b-4-commercial-results.json`.

| Layer | Status |
| --- | --- |
| Measured technical evidence | Accuracy, coverage, latency, GPU samples, reliability fixtures |
| Assumed business inputs | Volumes, manual minutes, wages, hardware, overhead (illustrative) |
| Modeled financial outcomes | Conservative/moderate/optimistic nets under those assumptions |
| Unmeasured manual times | Null until time study |
| Unmeasured electricity | Wattage/kWh null; excluded rather than invented |
| Actual customer ROI | **Not established** |

Illustrative monthly net (USD, rounded): conservative ~1.2k; moderate ~8.8k; optimistic ~31k. These are **not** realized business outcomes.

## 16. Known limitations

See [phase-7b-5-limitations-and-future-work.md](phase-7b-5-limitations-and-future-work.md). Headline limits: synthetic email generalization; invoice OCR/scan gap; sales exact-match brittleness; unmeasured human draft quality; inactive external paths; single inference slot; no proven customer ROI.

## 17. Deployment scope and readiness

| Scope | Assessment |
| --- | --- |
| Controlled localhost demonstration | **Ready** with live gate closed, external workflows inactive, invariants/parity green |
| Human-supervised deployment | Requires operator review queues, verification of financial fields, inactive-or-carefully-gated outbound channels |
| Broader production deployment | **Blocked** — hosting/TLS/failover/signing, image advisories, OAuth scope confirmation, EspoCRM HTTP recovery proof, native E2E matrix gaps |
| Gmail activation | Restricted; do not reconnect without scope confirmation; test-label filters only |
| Invoice OCR | Not production-autonomous; scans especially weak |
| Sales extraction | Assistance + correction; not set-and-forget CRM autonomy |

## 18. Final technical conclusions

1. The frozen architecture correctly separates probabilistic proposals from deterministic and human authorization.
2. Email selective-review adoption is evidence-backed for the evaluated synthetic corpora; production mailbox performance remains unproven.
3. Invoice value is assistive extraction plus strong deterministic reconciliation and trust boundaries—not autonomous AP.
4. Sales/support retain safer baseline prompts after frozen validation rejected regressions.
5. Localhost demonstration is appropriate; unrestricted production readiness is not.
6. Commercial tooling exists for planning; customer ROI requires measured operator inputs.

**Phase 7B.5 ends here.** Subsequent packaging and publication steps require separate owner authorization.
