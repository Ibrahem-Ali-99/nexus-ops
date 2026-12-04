# Phase 9A — Customer Acceptance Gap Audit

**Phase:** 9A  
**Date:** 2026-12-04  
**Scope:** Read-only evidence audit of local workspace `D:\NEXUS OPS` and published repository [Ibrahem-Ali-99/nexus-ops](https://github.com/Ibrahem-Ali-99/nexus-ops)  
**Constraint:** Feature freeze. No implementation, deployment, Docker mutation, external activation, or public push in this phase.

Companion deliverables:

- [Acceptance traceability matrix](phase-9a-acceptance-traceability-matrix.md)
- [Deployment options](phase-9a-deployment-options.md)
- [Phase 9 roadmap](phase-9-roadmap.md)

---

## 1. Executive verdict

NEXUS OPS is a substantially engineered, feature-frozen localhost platform with dense historical verification artifacts. It is **not** independently verified as clean-machine deployable, **not** covered by continuous CI, and **not** ready for unrestricted customer or production exposure.

| Claim class | Status |
| --- | --- |
| Controlled localhost stack documented and historically verified | **Partially verified** — prior phases recorded evidence; packaging phases did not re-run runtime |
| Independent engineer can deploy published release using only repo + docs | **Unverified / blocked** — clean-machine install explicitly untested; workflow bootstrap incomplete |
| Synthetic AI evaluation on frozen holdouts | **Verified** (committed scorecard; not native n8n; not customer mail) |
| Native n8n full business acceptance | **Incomplete** |
| Independent deployment verification | **Missing** |
| Production reliability / customer validation | **Missing** |

**Do not declare the product production-ready.** Existing docs already refuse that claim (`docs/security-deployment-checklist.md`, `README.md` limitations).

---

## 2. Evidence inventory

### 2.1 Local repository

| Fact | Evidence |
| --- | --- |
| Branch / HEAD | `master` @ `b296442` (“Add copyright notices and fix public-release dashboard backend packaging.”) |
| Git remotes in this workspace | **None** (`git remote -v` empty) |
| Compose stack | `compose.yaml` (`nexus-ops`) + disposable `compose.integration-7b3e.yaml` |
| Migrations | `database/migrations/` through `059_nexus_ops_phase_7b_3c_1_invoice_trust_boundary.sql` |
| Verification entrypoint | `scripts/verify-phase-7a.ps1` (Compose + SQL rollback + Node tests + dashboard + parity + optional Playwright) |
| Eval scorecard | `eval/results/phase-7b-5-final-scorecard.json` |
| Limitation register | `docs/phase-7b-5-limitations-and-future-work.md` |
| Release honesty flags | `release/phase-7c-release-manifest.json` → `clean_machine_install_tested_in_phase_7c: false` |
| CI workflows | **Absent** — no `.github/workflows` |
| Personal mailbox identifiers in operational exports | Present in local `workflows/*phase-5c-2*.export.json` (`@gmail.com`) |

### 2.2 Published repository

| Fact | Evidence |
| --- | --- |
| URL | https://github.com/Ibrahem-Ali-99/nexus-ops |
| Visibility | Public |
| Default branch | `main` |
| Tip commit (2026-12-04) | `efa0a36` — “Initial release of NEXUS OPS” |
| Approximate tree size | 716 paths |
| Releases | 0 GitHub Releases |
| LICENSE | **None** (404); `COPYRIGHT` asserts all-rights-reserved / no OSS license |
| `.github` CI | **Absent** |
| Clean-machine flag in published manifest | `false` (same honesty as local packaging) |
| Code search for `gmail.com` | API search returned `total_count: 0` (incomplete_results possible); treat as **better sanitized than local operational exports**, not as proof of complete PII audit |
| Divergence | Published tip ≠ local `b296442`; published is a packaged snapshot, not a live remote of this workspace |

### 2.3 Verification classes used in this audit

| Class | Meaning |
| --- | --- |
| **U** | Unit / contract tests over functions or workflow JSON |
| **I** | Integration against live localhost Postgres / dashboard (usually transactional rollback) |
| **S** | Synthetic evaluation (often direct Ollama / extractors) |
| **NW** | Native n8n workflow execution |
| **E2E** | Full business path including external providers |
| **ID** | Independent clean-machine deployment |
| **PR** | Sustained production reliability |
| **CV** | Real-world customer validation |

---

## 3. What has genuinely been verified

### 3.1 Strong / evidence-backed

1. **Synthetic final holdout metrics (S)** — Phase 7B.3F / 7B.5 scorecard with explicit denominators (`eval/results/phase-7b-5-final-scorecard.json`, `docs/phase-7b-5-executive-summary.md`).
2. **Deterministic invoice reconciliation fixtures (I)** — 15/15, 0 critical false accepts on disposable SQL matrix (distinct from extraction holdout).
3. **Security remediation artifacts (U/I/S)** — sales injection handoff controls, CRM lease reclaim SQL, invoice trust boundary (migration 059), dashboard privilege suites.
4. **Disposable backup drills and incident recovery records** — `docs/phase-7a-backup-and-restore.md`, incident R2/R3/R5/R6 docs + `eval/results/incident-*.json`.
5. **Documentation packaging consistency (static)** — Phase 7C `scripts/verify-phase-7c-docs.py` and honest non-claims in deployment/security guides.
6. **Loopback-oriented Compose design** — host binds for n8n / EspoCRM / dashboard on `127.0.0.1`; Postgres / Ollama / MariaDB unpublished (`compose.yaml`).

### 3.2 Partially verified

| Area | Why partial |
| --- | --- |
| Localhost readiness | Historically accepted (`docs/phase-7a-completion.md`, security checklist §A) but **not re-executed** in 7C or packaging phases |
| Workflow parity 23/23 | Proven on recovered operational n8n DB via `scripts/verify-workflow-parity.py`; **not** proven after clean import |
| Migration chain 001→059 | Scripts exist; empty-volume first boot not re-proven in packaging |
| Ollama `qwen3:8b` digest | Historically verified on reference GPU host; fresh-host re-pull not done in 7C |
| Telegram / Gmail / CRM live paths | Historical live IDs in earlier phase docs; currently inactive and not revalidated under freeze (`L-OPS-01`) |
| Linux deploy parity | Secret/migration/Ollama init have `.sh`; dashboard init and Ollama verify are Windows-skewed |
| Published release hygiene | Better than local operational tree for mailbox strings; no LICENSE; no CI; not installation-proven |

### 3.3 Unverified / missing

| Area | Status |
| --- | --- |
| Clean-machine / blank-host install (**ID**) | Explicitly false in manifest and deployment guide |
| Full native n8n business matrix (**NW**) | Incomplete (`L-OPS-04`); 7B.3F used direct inference |
| Customer mailbox / third-party acceptance (**CV**) | Missing (`L-AI-01`) |
| Continuous CI green builds | No workflows |
| Cross-host failover / off-host custody (**PR**) | Untested |
| EspoCRM HTTP uncertain-write recovery | Unproven (`L-SEC-02`) |
| Gmail OAuth scope URI confirmation | Open (`L-SEC-03`) |
| Sustained reliability / SLO evidence | Missing |
| Customer-accessible isolated demo with HTTPS + auth | Not built; personal deployment must not be exposed |

---

## 4. Independent deployment readiness

### 4.1 What an independent engineer has today

From published repo alone:

- Compose + Dockerfiles + `.env.example`
- Secret init scripts (PowerShell + Bash)
- Migration appliers
- Deployment guide and configuration reference
- Workflow export JSON files
- Dashboard build path
- Honest limitation statements

### 4.2 Concrete blockers (P0)

| ID | Blocker | Evidence |
| --- | --- | --- |
| D-P0-01 | Clean-machine install never verified | `release/phase-7c-release-manifest.json` verification block; `docs/deployment-guide.md` §Verification status; `docs/phase-7c-deployment-signoff.md` |
| D-P0-02 | No reproducible first-boot workflow importer for required 23 workflows + credential binding | Deployment guide defers to UI import; parity/sync scripts assume existing n8n state |
| D-P0-03 | Acceptance invariants encode recovered-instance floors/digest (`email_floor=163`, `crm_floor=334`, digest `f49fd8d3…`) | Manifest invariants; `tests/phase-7a-invariants.sql`; backup drill constants — fail on empty greenfield DB |
| D-P0-04 | Ollama requires NVIDIA GPU (`gpus: all`); no supported CPU fallback | `compose.yaml` ollama service; deployment guide hardware section |
| D-P0-05 | Local workspace still contains personal mailbox identifiers in operational exports; published tree must remain the only candidate public source and needs ongoing PII audit | Local grep hits in `workflows/*phase-5c-2*` |
| D-P0-06 | Credential bootstrap remains manual UI work with incomplete greenfield runbook | `docs/engineering-handover.md` credential section; phase docs assume recovered credentials |

### 4.3 Serious friction (P1)

| ID | Issue |
| --- | --- |
| D-P1-01 | Missing `init-dashboard.sh` / `verify-ollama.sh` |
| D-P1-02 | `.env.example` Ollama knobs not wired into Compose env interpolation |
| D-P1-03 | Ollama init scripts hardcode container name `nexus-ops-ollama-1` |
| D-P1-04 | Doc drift (7C signoff still says README was not redesigned; current README is productized) |
| D-P1-05 | Backup drill gates assume recovered floors — misleading for greenfield acceptance |
| D-P1-06 | Published commit and local HEAD diverge; no local remote tracking |

### 4.4 Desirable (P2)

TLS/RBAC/SSO, image advisory remediation program, LICENSE decision for public norms, CPU inference path, Kubernetes/PaaS packaging.

---

## 5. Acceptance testing coverage (summary)

Full matrix: [phase-9a-acceptance-traceability-matrix.md](phase-9a-acceptance-traceability-matrix.md).

Headline gaps:

- Final AI scores are **S**, not **NW** / **E2E** / **CV**.
- Dashboard browser suites exist but require local Chrome + operator secrets; not CI.
- Duplicate prevention and lease recovery have disposable SQL/system evidence; not continuous.
- Backup restore proven on disposable/incident paths; not independent cutover.
- Security boundaries partially proven; not immunity; residual image advisories and scope URI gap remain.

Missing acceptance scenarios (selected):

1. Blank host → secrets → up → migrations → import workflows → parity → dashboard login → synthetic business lane without recovered floors.
2. Native n8n wall-time matrix for email / invoice / sales / support under freeze-safe fixtures.
3. Controlled inactive-to-active channel activation with invariants and rollback.
4. Customer-representative mailbox corpus under supervised review (not author-synthetic only).
5. Isolated customer demo: HTTPS, auth, rate limits, no outbound Gmail/Telegram mutation, reset drill.
6. Off-host backup restore onto a second machine meeting stated RTO/RPO.

---

## 6. CI/CD readiness

**Current state:** No GitHub Actions (local or published). “Green” is operator narrative + committed JSON.

### Proposed architecture (do not implement in 9A)

| Lane | Runs on | Purpose | Must not pretend |
| --- | --- | --- | --- |
| **L0 Static** | Free GitHub-hosted runner | Secret pattern scan, workflow JSON schema/lint, docs link check (`verify-phase-7c-docs.py`), Compose config dry parse where secrets templated, license/PII guards | Runtime health |
| **L1 Unit** | Free runner | `node --test` contract suites; pure Python unittest (`test_docker_resource_guard.py`, commercial calculator) | Live DB / GPU |
| **L2 Container build** | Free runner | Build `Dockerfile.n8n`, `Dockerfile.espocrm`, `dashboard/Dockerfile`; no `up` against operational volumes | Full stack boot |
| **L3 Clean-env deploy** | Ephemeral VM / self-hosted runner with Docker (+ optional GPU) | Fresh volumes, secrets, migrations, import, healthchecks | Customer E2E |
| **L4 Acceptance** | Controlled lab host | Native n8n fixtures + dashboard browser + backup drill | Production SLO |
| **L5 GPU eval** | GPU runner only | Ollama digest pin + synthetic holdout smoke (subset) | Marketing accuracy badge |

Badges allowed only for L0–L2 jobs that actually execute. Do not badge “production ready” from docs checks.

---

## 7. Customer-accessible deployment feasibility

See [phase-9a-deployment-options.md](phase-9a-deployment-options.md) for costs and constraints.

Non-negotiable for any customer-facing instance:

- **Never** expose the existing personal deployment.
- Keep external mutation channels disabled unless separately authorized.
- Use privacy-safe synthetic or customer-provided sanitized records only.
- Require HTTPS + authentication + rate limiting + resource isolation + reset/recovery drill evidence.

**Cost reality:** Free CPU tiers (OCI Always Free 2 OCPU / 12 GB; Fly.io ~$5/mo personal free allowance) cannot honestly host the documented GPU Ollama path. Low-cost CPU VPS (~€16–€30/mo class for 16–32 GB RAM) may host orchestration UI only with severe AI latency or remote inference. Always-on GPU rental is typically **hundreds of USD/month** (e.g. Runpod RTX 4090 Secure Cloud listed at **$0.89/hr** ≈ **$650/mo** if left running). Free GPU hosting is not a sustainable acceptance strategy.

---

## 8. Security and operational readiness

### 8.1 Restricted customer-accessible demo (narrow scope)

Required before any outsider reaches a demo:

| Requirement | Priority | Notes |
| --- | --- | --- |
| Isolated host / account / volumes | P0 | Separate from personal stack |
| Loopback + reverse proxy HTTPS + auth | P0 | Checklist §C currently open |
| External publishers inactive; outbound mutation blocked | P0 | Demo posture |
| Synthetic data only / reset procedure | P0 | Privacy |
| Rate limits / resource caps | P0 | Protect Ollama/Postgres |
| Secrets escrow + no secret disclosure in repo | P0 | Ongoing |
| Image advisory review for exposed surface | P1 | Residual advisories today |
| Monitoring + kill switch | P1 | Incident response |

### 8.2 Broader production deployment

Additional P0/P1 from checklist §C and limitation register: Gmail scope confirmation, multi-operator RBAC/SSO, off-host backup custody/signing, failover proof, EspoCRM uncertain-write recovery, staffing for mandatory human review of money and support drafts, SLO/alerting, residual CVE remediation policy.

### 8.3 Sustained reliability / monitoring / IR / DR

| Need | Current evidence | Gap |
| --- | --- | --- |
| Reliability soak | Point-in-time system benchmarks / incidents | No multi-day soak under load |
| Monitoring | Internal monitoring workflow exists but inactive under demo posture | No production on-call ownership model |
| Incident response | Strong written incident trail for R2–R6 | Needs customer-demo runbook + contacts |
| Disaster recovery | Disposable drills + operational restore docs | No measured cross-host RTO/RPO acceptance |

Authoritative expectation mapping (translated to NEXUS OPS): Microsoft Azure Well-Architected continuous validation (unit → smoke → UI → load/chaos) and NIST SP 800-53 CP-9 / CP-4 style backup integrity testing and contingency-plan testing. Restore evidence, not backup-file existence, is the acceptance bar.

---

## 9. Customer acceptance evidence expectations

Prospective customers should be able to verify capabilities without marketing prose. Measurable criteria:

1. **Installation Qualification (IQ):** Published commit SHA + image digests + migration tip match release notes; blank-host install procedure completes with recorded timestamps.
2. **Operational Qualification (OQ):** Scripted scenarios pass against the installed system (dashboard auth; synthetic email route; invoice trust boundary forces review when required; CRM lease reclaim; backup restore drill).
3. **Evidence pack:** Commit IDs, command transcripts, result JSON, screenshots with dates, known-failure list.
4. **Honest metrics:** Publish denominators and method class (S vs NW vs E2E). Do not present synthetic 100% email accuracy as production mailbox proof.
5. **Security boundary demo:** Prove inactive external publishers, loopback/proxy controls, and refusal of unauthorized actions.
6. **Recoverability:** Isolated restore meeting stated RTO/RPO (NIST CP-9 testing spirit).
7. **Human-control proof:** Invoice money fields and support sends require human authorization paths.

Sources informing these criteria: Microsoft Learn mission-critical deployment/testing guidance; NIST SP 800-53 Rev. 5 contingency/backup controls; industry handover acceptance practice emphasizing restore tests over backup logs.

---

## 10. Prioritized remediation requirements

### P0 — blocks independent deployment or safe customer access

1. Prove clean-machine install from published commit; record evidence.
2. Ship greenfield bootstrap: workflow import allowlist, credential checklist, greenfield invariants (floors from empty DB).
3. Resolve GPU requirement messaging and either (a) require NVIDIA host with verify script or (b) document unsupported CPU path with measured latency.
4. Build isolated demo environment plan (never personal host); HTTPS/auth/rate-limit/reset.
5. Maintain PII-clean public tree; keep local personal exports out of publication.
6. Confirm no secret material in public history.

### P1 — blocks credible customer acceptance / broader production

1. Add L0–L2 CI on GitHub free runners; separate GPU/eval lanes.
2. Native n8n acceptance matrix for core lanes under freeze-safe fixtures.
3. Close EspoCRM HTTP uncertain-write recovery proof or document as known defect with mitigation.
4. Confirm Gmail OAuth scopes before any reconnect discussion.
5. Off-host backup custody + second-host restore drill with measured RTO/RPO.
6. Image advisory remediation or written risk acceptance per deployment scope.
7. Customer-facing acceptance pack (IQ/OQ) derived from this audit.

### P2 — desirable

1. Linux script parity (`init-dashboard.sh`, `verify-ollama.sh`).
2. Compose/env knob alignment for Ollama.
3. Dashboard frontend unit tests.
4. LICENSE policy decision (still all-rights-reserved is valid; document distribution terms clearly).
5. Soak tests, capacity planning beyond `OLLAMA_NUM_PARALLEL=1`.
6. Optional remote inference adapter architecture (keeps business data local) — design only until approved.

---

## 11. Explicit scope exclusions (Phase 9A)

- No feature development or prompt optimization adoption
- No Docker/WSL restart, compose down, prune, volume removal
- No operational DB / workflow / credential / safety-gate changes
- No external automation activation
- No ATLAS / TITAN / unrelated project changes
- No public exposure of local services
- No secret disclosure
- No purchases
- No push to public release
- No claim of production readiness

---

## 12. Executive summary

**Most important findings**

1. Feature set and evaluation archive are strong for a **controlled localhost** engineering portfolio; packaging docs are unusually honest about unverified clean-machine install.
2. Independent deployment from the public repo is **not yet proven** — missing bootstrap automation, greenfield invariants, and a recorded blank-host run.
3. Customer acceptance cannot rest on synthetic holdouts alone; native n8n, install IQ/OQ, restore drills, and security boundaries are still required.
4. There is **no CI**. Free runners can own static/unit/image-build lanes; GPU eval and full acceptance must stay on specialized hosts.
5. A customer-accessible demo is feasible only as an **isolated** low-cost CPU or paid GPU environment with hard safety gates — not by exposing the personal stack. Always-on GPU cost is the dominant unavoidable expense if local `qwen3:8b` UX is required.

**Recommended next milestone:** Phase **9B — Clean-machine deployment verification and greenfield bootstrap** (see roadmap).

**Expected costs (order-of-magnitude, excl. VAT/tax):** documentation/CI engineering time only for 9B–9C; optional blank VM **~€16–€30/mo** for CPU deploy rehearsal; optional always-on GPU demo **~$180–$650+/mo** depending on GPU tier, or burst GPU for scheduled demos only.

**Unresolved decisions**

- Require NVIDIA for all supported installs vs invest in CPU/remote-inference posture
- Whether customer demo uses synthetic-only data forever vs supervised customer corpus
- Distribution terms (all-rights-reserved vs limited evaluation license)
- Whether public GitHub tracks local master or remains a curated snapshot

**Concrete completion criteria for Phase 9A**

- [x] Audit local + published evidence without mutating infrastructure
- [x] Deliver gap audit, traceability matrix, deployment options, roadmap
- [x] Classify P0/P1/P2 without declaring production readiness
- [x] Commit documentation locally only; do not push

Phase 9A is complete when this documentation set is committed locally.
