# Phase 9 Roadmap — Deployment Verification and Customer Acceptance

**Origin:** Phase 9A gap audit (2026-12-04)  
**Product posture:** Feature-frozen business capability set  
**Rule:** Prefer verification, packaging, safety, and evidence over new features

Related:

- [phase-9a-customer-acceptance-gap-audit.md](phase-9a-customer-acceptance-gap-audit.md)
- [phase-9a-acceptance-traceability-matrix.md](phase-9a-acceptance-traceability-matrix.md)
- [phase-9a-deployment-options.md](phase-9a-deployment-options.md)

---

## Phase map

| Phase | Name | Primary outcome |
| --- | --- | --- |
| **9A** | Gap audit | Evidence-based readiness picture + docs (this set) |
| **9B** | Clean-machine deployment verification | Independent install proof + greenfield bootstrap |
| **9C** | Native end-to-end business acceptance | Traceable OQ on greenfield deployed components |
| **9D** | CI foundation | Honest automated gates on free runners |
| **9E** | Security & reliability qualification | Isolated Trivy/auth/soak/DR evidence (Approach C) |
| **9F** | Customer showcase / monitoring hardening | Outsider access posture + sustained ops for chosen scope |
| **9G** | Customer acceptance pack | IQ/OQ evidence kit a prospect can re-run |

Note: Original draft ordered CI before the native harness. Execution authorized Phase **9C** as native E2E acceptance; CI is deferred to **9D**.

Each later phase requires explicit owner authorization before mutating infrastructure or spending money.

---

## 9A — Customer acceptance gap audit (complete when docs committed)

### Objectives

- Distinguish verified / partial / missing evidence
- Identify P0/P1/P2 blockers
- Propose CI and hosting options without implementing them

### Deliverables

- `docs/phase-9a-customer-acceptance-gap-audit.md`
- `docs/phase-9a-acceptance-traceability-matrix.md`
- `docs/phase-9a-deployment-options.md`
- `docs/phase-9-roadmap.md`

### Completion criteria

- [x] Local + published repo inspected
- [x] No infrastructure mutation
- [x] Findings prioritized
- [x] Local documentation commit only

### Exclusions

Implementation, deployment, purchases, public push, feature work.

---

## 9B — Clean-machine deployment verification and greenfield bootstrap

### Objectives

Prove an independent engineer can stand up the published release on a blank host using repository + documentation only.

### Milestones

1. **Greenfield invariant pack** — replace recovered floors/digest gates with empty-DB acceptance checks; keep recovered-host pack separate.
2. **Workflow bootstrap** — deterministic import of required workflows (23/23 target) from versioned exports; document inactive ID enforcement.
3. **Credential runbook** — step checklist for Postgres app role, Ollama, EspoCRM API, dashboard operator; no secrets in git.
4. **Script parity** — add missing POSIX helpers where Windows-only gaps block Linux installs (`init-dashboard`, `verify-ollama`).
5. **Blank-host rehearsal** — disposable VM or wiped volumes; record IQ evidence (commands, digests, timestamps). Prefer isolated resources; never destroy personal operational volumes.
6. **Hardware matrix statement** — NVIDIA required vs unsupported CPU path with explicit non-support until measured.

### Exit criteria

- [x] Recorded successful **isolated greenfield** install (Windows host project `nexus-ops-9b-greenfield`) — **not** independent clean-host
- [x] Migrations tip 059 on empty DB
- [x] Workflow bootstrap 23/23 + dependency graph after import
- [x] Dashboard healthchecks green
- [x] Greenfield invariants pass without floors 163/334
- [x] Deployment guide verification table updated (isolated vs clean-host distinguished)
- [x] Local release candidate PII-scanned (`release/phase-9b-candidate/`)
- [ ] Independent clean-host / blank Linux IQ (deferred; do not claim)

### Exclusions

Live Gmail/Telegram activation; customer internet exposure; feature changes; ATLAS.

### Dependencies / decisions

GPU remains reference; CPU measured impractical for interactive `qwen3:8b`. Clean-host Linux IQ remains for Phase 9C+ external runner.

---

## 9C — Native end-to-end business acceptance (complete when evidence committed)

### Objectives

Map each major business capability to automated scenarios that exercise **deployed** greenfield components (native n8n where claimed), with honest provider classification.

### Milestones

1. Deterministic runner `scripts/run_phase_9c_acceptance.py` against `nexus-ops-9b-greenfield`.
2. OQ/SEC scenarios from the traceability matrix (email, finance, sales/CRM, support, HITL, dashboard, failure).
3. Actual EspoCRM HTTP; Gmail/Telegram substitutes only; live publishers muted.
4. JSON + JUnit + HTML evidence under `eval/results/phase-9c-*`.
5. Docs + updated matrix; local commit only (no public push).

### Exit criteria

- [x] 44/44 scenarios passed on greenfield (`eval/results/phase-9c-acceptance-results.json`)
- [x] Native workflows executed for core business paths
- [x] Actual CRM HTTP exercised; substitutes not claimed as live
- [x] Critical safety/authorization scenarios pass; operational stack preserved
- [x] Remaining limitations documented in `docs/phase-9c-end-to-end-acceptance.md`

### Exclusions

CI implementation; customer-facing hosting; live Gmail/Telegram enablement; feature work; public push.

---

## 9D — CI foundation (honest automation)

### Objectives

Add reproducible checks that cannot be mistaken for production readiness badges.

### Milestones

1. **L0 Static** — secret/PII patterns, docs verifier, workflow JSON lint, Compose file parse with dummy env.
2. **L1 Unit** — `node --test` contract suites + pure Python unittests on GitHub-hosted runners.
3. **L2 Image build** — build Dockerfiles; cache; no operational `compose up`.
4. **Linux IQ** — disposable `nexus-ops-9d-ci` without reference-model pull.
5. **Acceptance bridge** — Phase 9C reports integrated with explicit historical vs hosted provenance.
6. **Docs + sanitized candidate** — publication plan; stop before public push.

### Exit criteria

- [x] `.github/workflows` authored locally (`ci-verify`, `ci-linux-iq`, `ci-acceptance-full`)
- [x] Tier A/B/C separation documented; no false GitHub-hosted 44/44 claim
- [x] Sanitized `release/phase-9d-candidate` packager + publication plan
- [ ] Workflows executed green on the public GitHub repository (post-authorization)
- [ ] Branch protection enabled on public repo (owner action after publish)

### Exclusions

Full stack GPU eval in free runners; spending on GPU CI until budget approved; public push without owner authorization.

---

## 9E — Security and operational reliability qualification (Approach C)

### Objectives

Produce measurable security, 15-minute soak preflight, controlled failure recovery, and disposable disaster-recovery evidence against isolated `nexus-ops-9b-greenfield` without touching operational infrastructure.

### Milestones

1. Classify all Trivy HIGH findings (no silent suppressions).
2. Runtime security exercises (dashboard auth/origin/throttle, DB privs, loopback binds).
3. Controlled greenfield stop/start recovery timings.
4. Greenfield backup → restore into disposable `nexus-ops-dr-*` resources only.
5. 15-minute reliability preflight with abort thresholds; authorize 4h soak only when safe.
6. Customer-exposure readiness doc distinguishing restricted showcase vs production blockers.

### Exit criteria

- [x] Trivy 53 HIGH rows / 13 unique CVEs classified (`eval/results/phase-9e-trivy-analysis.json`)
- [x] Security runner evidence + findings matrix (runtime controls pass; OpenSSL HIGHs remain customer-exposure blockers)
- [x] Failure-recovery timings recorded on greenfield
- [x] Disposable DR postgres restore measured (~3 s integrity step)
- [x] 15-minute preflight completed (900.11 s); **4h soak not authorized** (free RAM &lt; 4 GiB) → sustained reliability **incomplete**
- [x] Docs: `docs/phase-9e-*.md`
- [x] Phase **9E.1** OpenSSL remediation (`3.5.10`) — Trivy OpenSSL blockers cleared; soak still incomplete
- [x] Phase **9F** Option 1+2 implemented locally (static showcase + supervised runbook); **public deploy pending authorization**

### Exclusions

Purchases; public exposure; Docker Desktop/WSL restarts; operational mutations; claiming production readiness; suppressing findings for a green security report.

---

## 9F — Customer showcase (Option 1 + 2) + sustained-ops backlog

### Objectives (authorized 2026-12-04)

Ship a **free public interactive dashboard** of the real Operations Command Center against sanitized precomputed records, keep supervised full-stack walkthroughs optional, and defer dedicated GPU hosting.

### Milestones

1. [x] Feasibility options + owner approval (Option 1 + 2; GPU deferred)
2. [x] Verify free hosting limits (Cloudflare Pages preferred; GitHub Pages fallback)
3. [x] Sanitized fixture export from greenfield-verified workflows
4. [x] Showcase mode reusing real dashboard components + dark mode + disclosures/evidence links
5. [x] Local verification (`eval/results/phase-9f-showcase-verification.json`)
6. [x] Option 2 supervised walkthrough runbook (no public local-stack exposure)
7. [x] Public Cloudflare Pages free deploy (`https://nexus-ops-xf9.pages.dev`); workers.dev fallback retained
8. [ ] Sustained-ops backlog (soak/DR/RTO) remains tracked for live-API scopes — incomplete from 9E

### Exit criteria

- [x] Interactive static showcase verified locally
- [x] Public HTTPS showcase URL live (`nexus-ops-xf9.pages.dev`)
- [x] Scope distinction preserved (precomputed public demo ≠ production; Option 2 supervised only)
- [ ] Live-API restricted showcase / soak/DR — still incomplete

**Phase 9F closed** for Option 1+2 static showcase + supervised runbook. Proceed to 9G only under separate authorization.

### Exclusions

Purchases; public full-stack; unsupervised tunnels; dedicated GPU; claiming production readiness.

---

## 9G — Customer acceptance pack

### Objectives

Package independently re-runnable IQ/OQ evidence so a prospect can verify capabilities without promotional claims.

### Milestones

1. Acceptance binder: overview, architecture, known limits, metric method classes.
2. IQ checklist bound to commit SHA + digests.
3. OQ checklist bound to 9D harness outputs.
4. Security boundary demonstration script.
5. Commercial appendix labeled illustrative only (reuse 7B.4 discipline).
6. Optional supervised customer corpus protocol (still not feature work).

### Exit criteria

- [ ] Third party can follow binder on isolated host and reproduce pass/fail
- [ ] Every major claim cites evidence class (U/I/S/NW/E2E/ID)
- [ ] Explicit non-claims signed
- [ ] No production-ready declaration unless P0s closed and scope is narrowly defined

### Exclusions

Marketing website rewrite; ROI guarantees; legal contract templates beyond technical acceptance.

---

## Cross-phase priority backlog (from 9A)

### P0

1. Clean-machine proof + greenfield bootstrap (9B)
2. Isolated demo safety controls before outsider access (9E)
3. PII-clean publication hygiene (continuous)
4. GPU/CPU support honesty (9B)
5. Backup restore acceptance without recovered floors (9B/9F)

### P1

1. CI L0–L2 (9C)
2. Native acceptance matrix (9D)
3. EspoCRM uncertain-write recovery proof or mitigation (9D/9F)
4. Gmail scope confirmation before any reconnect (gated)
5. Off-host DR evidence (9F)
6. Customer IQ/OQ pack (9G)

### P2

1. Linux script parity polish
2. Compose/env alignment
3. Dashboard unit tests
4. Distribution license policy clarity
5. Capacity planning beyond single inference slot

---

## Explicit global exclusions for Phase 9

- New business features or prompt candidate adoption without a separate approved phase
- Exposing personal deployment to the internet
- Quiet activation of Gmail/Telegram/CRM mutation publishers
- ATLAS / TITAN / unrelated system changes
- Declaring unrestricted production readiness without P0 closure and scoped evidence
- Misleading CI badges
- Purchases without owner approval

---

## Recommended immediate next step

**Start Phase 9B** after owner approval: greenfield invariants + workflow bootstrap + blank-host IQ on isolated resources.

**Success signal for “Phase 9 complete” (all of 9A–9G):** a prospect can install from the public commit, run the acceptance pack, and independently confirm stated capabilities and limits for a narrowly scoped deployment — without trusting marketing language or the personal lab’s historical state.
