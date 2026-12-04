# Phase 9A — Acceptance Traceability Matrix

**Phase:** 9A (read-only baseline) · **Updated after Phase 9C native E2E**  
**Companions:** [Customer acceptance gap audit](phase-9a-customer-acceptance-gap-audit.md) · [Phase 9C E2E acceptance](phase-9c-end-to-end-acceptance.md)

## Legend

| Code | Class |
| --- | --- |
| U | Unit / contract (functions, workflow JSON) |
| I | Integration (live localhost Postgres/dashboard; usually rollback) |
| S | Synthetic evaluation (often direct model/extractor calls) |
| NW | Native n8n workflow execution |
| E2E | Full business path with external providers |
| ID | Independent clean-machine deployment |
| PR | Production reliability / soak |
| CV | Real-world customer validation |
| HL | Historical live evidence (point-in-time; not continuous) |

**Evidence quality:** Verified = committed result/docs with method disclosed · Partial = incomplete method or stale · Missing = no credible proof.

---

## Matrix

| Capability | Primary evidence paths | Classes present | Exercises real deployed components? | Gap / missing acceptance scenarios | Priority |
| --- | --- | --- | --- | --- | --- |
| **Email intake, classification, routing** | Prior U/I/S/HL; **Phase 9C** `9C-EMAIL-01…06` via native Email Intake on greenfield (`eval/results/phase-9c-acceptance-results.json`) | U, I, S, HL, **NW** | **Yes (9C NW)** on greenfield; live Gmail still inactive | Third-party mailbox (**CV**); clean-host re-run | P1 → CV |
| **Invoice extraction** | Prior S/I; **Phase 9C** `9C-FIN-07…10` native Invoice Processing | U, I, S, HL, **NW** | **Yes (9C NW)** digital/malformed/scan/adversarial fixtures | Customer corpus quality thresholds; UX proof | P1 |
| **Invoice validation / reconciliation / approval** | Prior I/S; **Phase 9C** `9C-FIN-01…06` native recon + `9C-HITL-*` substitute approval | I, S, HL, **NW** | **Yes (9C NW)**; Telegram live path inactive | Live bot sandbox; money-field UX demo | P1 |
| **Sales qualification** | Prior S; **Phase 9C** `9C-SALES-*` + native sales path in `9C-EMAIL-01` | U, S, HL, **NW**, I | **Yes (9C)** greenfield native + SQL | Customer-representative lead corpus | P1 |
| **CRM synchronization** | Prior I; **Phase 9C** `9C-CRM-01…03`, support/sales CRM HTTP | I, S, HL, **E2E-HTTP** | **Yes — actual EspoCRM HTTP** on greenfield | Clean-host credential bootstrap; soak | P0 closed on greenfield |
| **Support categorization / priority / SLA / response** | Prior U/I/S; **Phase 9C** `9C-SUP-01…05` | U, I, S, HL, I | **Yes (9C)** CRM case sync HTTP; no customer send | Human draft rating; live SLA publisher | P1 |
| **Telegram notifications / human authorization** | Prior U/I; **Phase 9C** HITL substitute (`simulated_telegram_substitute`) | U, I, HL, **NW-sub** | Resolver + harness on greenfield; **not** live Telegram | Controlled sandbox bot; multi-operator RBAC | P1 |
| **Dashboard functionality / operational actions** | Prior I; **Phase 9C** `9C-DASH-01…04` | U, I, **NW-API** | **Yes** greenfield dashboard auth/deny | CI packaging; customer-demo auth story | P1 |
| **Duplicate prevention / idempotency** | Prior I; **Phase 9C** email/recon/HITL/sales/support duplicate scenarios | I, S, **NW** | **Yes (9C)** | Post-restore NW; CI regression | P1 |
| **Failure recovery / retry** | Prior I; **Phase 9C** `9C-FAIL-*`, CRM uncertain/retry | I, S, **NW** | **Yes (9C)** greenfield | Latency matrix; soak | P1 |
| **Security boundaries / authorization** | Prior U/I; **Phase 9C** malicious email/invoice/support + dashboard deny + publisher mute | U, I, S, **NW** | **Yes (9C)** | Demo exposure advisories | P0/P1 |
| **Backup and restoration** | Prior docs/tools | Disposable verify, operational HL, U | Unchanged in 9C | Greenfield backup acceptance; off-host restore | P0 |
| **Independent deployment** | Phase 9B isolated IQ; not blank Linux | Docs + **ID-partial** | Isolated greenfield yes; clean-host **no** | Blank-host IQ | P0 |
| **Production reliability** | System benchmarks 7B.2D | S, partial | Not sustained | Multi-day soak | P1 |
| **Customer validation** | None | — | — | Supervised customer pilot | P1 |

---

## Scorecard snapshot (synthetic — not acceptance by itself)

From `eval/results/phase-7b-5-final-scorecard.json` / `docs/phase-7b-5-executive-summary.md`:

| Area | Headline | Method class |
| --- | --- | --- |
| Email | 100% label accuracy n=120; 62.5% auto coverage | S (not mailbox) |
| Invoice extraction | 47.5% exact n=40; scanned 0% n=8 | S |
| Invoice recon | 15/15; 0 critical false accepts | I disposable SQL |
| Sales | 45% strict exact; 88.3% qual/CRM | S |
| Support | 87.3% category; 100% priority (scored) | S |

Disclaimer in scorecard: “Synthetic holdouts are not production mailbox proof.”

---

## Coverage heatmap

| Class | Present at scale? | Notes |
| --- | --- | --- |
| U | Yes | Strong contract coverage of exports/helpers |
| I | Yes | SQL rollback culture is a major strength |
| S | Yes | Final claims rest here |
| NW | **Yes (Phase 9C greenfield)** | Email/finance/HITL/doc smoke on `nexus-ops-9b-greenfield` |
| E2E | Partial | EspoCRM HTTP actual; Gmail/Telegram simulated/inactive |
| ID | Partial | Isolated greenfield IQ (9B); blank Linux still open |
| PR | No | Incidents ≠ soak program |
| CV | No | Not started |

---

## Recommended acceptance scenarios

| ID | Status after Phase 9C |
| --- | --- |
| IQ-01 Blank host install | **Still open** (9B isolated only) |
| OQ-01 Synthetic email route | **Done** — `9C-EMAIL-*` |
| OQ-02 Invoice trust boundary | **Done** — `9C-FIN-08/10` (+ recon suite) |
| OQ-03 CRM lease / retry reclaim | **Done** — `9C-CRM-02/03`, `9C-FAIL-04` |
| OQ-04 Dashboard privilege | **Done** — `9C-DASH-04`, `9C-FAIL-03` |
| OQ-05 Backup restore | **Still open** |
| SEC-01 External mute | **Done** — `9C-PRE-03`, `9C-FAIL-02` |
| NEG-01 No recovered invariants | **Done** — `9C-PRE-01` + Phase 9B invariants |

Remaining measurable work: blank-host IQ, backup/restore OQ, live-provider CV, CI packaging.

---

## Explicit non-claims

- Passing U/I/S suites does not equal customer acceptance.
- Historical HL evidence does not substitute for re-verification after packaging.
- Commercial calculator outputs are not ROI acceptance (`L-COM-03`).
