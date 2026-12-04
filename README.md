# NEXUS OPS

![NEXUS OPS](docs/product/media/nexus-ops-banner.svg)

NEXUS OPS is a self-hosted business operations automation platform that combines workflow orchestration, local AI inference, deterministic business rules and human-controlled approvals.

It helps operations teams triage inbound work, prepare finance and CRM records, and supervise AI-assisted decisions with auditable controls — running on your infrastructure with local model inference.

[Documentation](docs/README.md) · [Product overview](docs/product/overview.md) · [Architecture](docs/architecture.md) · [Technical evaluation](docs/phase-7b-final-evaluation.md) · [**Public interactive showcase**](https://nexus-ops-xf9.pages.dev)

> **Public showcase:** [https://nexus-ops-xf9.pages.dev](https://nexus-ops-xf9.pages.dev) — real Operations Command Center UI against **precomputed, sanitized** business records. It does **not** execute live AI workflows and does not connect to operational infrastructure. Details: [Phase 9F public showcase](docs/phase-9f-public-showcase.md) · [Cloudflare ownership](docs/phase-9f-cloudflare-ownership.md).

![n8n](https://img.shields.io/badge/n8n-2.49.8-EA4B71?style=flat-square)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-18.7-4169E1?style=flat-square)
![Ollama](https://img.shields.io/badge/Ollama-qwen3%3A8b-1a1a1a?style=flat-square)
![EspoCRM](https://img.shields.io/badge/EspoCRM-10.0.11-6B8E23?style=flat-square)
![Docker Compose](https://img.shields.io/badge/Docker-Compose-2496ED?style=flat-square)
![Dashboard](https://img.shields.io/badge/Dashboard-FastAPI%20%2B%20React-009688?style=flat-square)

<!-- Badges resolve after workflows exist on the public GitHub repository. -->
[![CI Verify](https://github.com/Ibrahem-Ali-99/nexus-ops/actions/workflows/ci-verify.yml/badge.svg)](https://github.com/Ibrahem-Ali-99/nexus-ops/actions/workflows/ci-verify.yml)
[![CI Linux IQ](https://github.com/Ibrahem-Ali-99/nexus-ops/actions/workflows/ci-linux-iq.yml/badge.svg)](https://github.com/Ibrahem-Ali-99/nexus-ops/actions/workflows/ci-linux-iq.yml)

---

## Product overview

NEXUS OPS orchestrates business workflows in **n8n**, uses **local Ollama inference** for structured AI proposals, enforces outcomes with **PostgreSQL** business rules, and surfaces work through an **operations dashboard** for human review. Optional **EspoCRM** integration supports gated CRM synchronization.

AI proposals are never treated as payment authority, unsupervised CRM write authority or outbound-message authority. Deterministic validation, trust boundaries and operator approval authorize consequential actions.

Supported documentation posture: **controlled localhost deployment** with loopback binds and external publishers inactive by default. Broader production requires additional controls — see [security checklist](docs/security-deployment-checklist.md).

---

## Core capabilities

| Capability | Description |
| --- | --- |
| Email intelligence | Classification and selective automatic routing with human-review holds |
| Finance automation | Invoice extraction assistance, trust-boundary review, deterministic reconciliation |
| Sales operations | Lead field extraction, qualification and CRM decision assistance under lease/claim controls |
| Support intelligence | Category, priority and draft assistance with mandatory human draft review |
| Operations dashboard | Workspace, review queues, monitoring and audit on loopback |
| Local inference | `qwen3:8b` via Ollama — no paid inference API in the current architecture |

![Business workflows](docs/product/media/business-automation-workflow.svg)

---

## Architecture

![System architecture](docs/product/media/system-architecture.svg)

```mermaid
flowchart LR
  Operator --> Dashboard
  Operator --> n8n
  n8n --> Ollama
  n8n --> PostgreSQL
  n8n --> EspoCRM
  Dashboard --> PostgreSQL
  Ollama -. proposals .-> PostgreSQL
  PostgreSQL --> Gates[Deterministic gates]
  Gates --> Review[Human review]
  Review --> Actions[Gated actions]
```

Details: [Architecture](docs/architecture.md) · [Configuration reference](docs/configuration-reference.md)

---

## Business workflows

```mermaid
flowchart TD
  Inbound[Inbound email] --> Route[Classify and route]
  Route -->|finance| Invoice[Extract invoice]
  Route -->|sales| Sales[Extract and qualify]
  Route -->|support| Support[Categorize and draft]
  Route -->|hold| Review[Human review]
  Invoice --> Recon[Validate and reconcile]
  Recon --> Approve[Approval queue]
  Sales --> Lease[Lease and claim gates]
  Lease --> CRM[CRM readiness review]
  Support --> Draft[Draft review]
```

Trust boundary model:

![Human approval and trust boundary](docs/product/media/human-approval-trust-boundary.svg)

---

## Operations dashboard

![Operations overview](docs/assets/screenshots/operations-overview.png)

The operations dashboard provides supervised workspace views for overview, inbox, finance, sales, support, human review, monitoring and audit. Scoped operator actions do not replace n8n as the automation engine.

Additional captured views: [Product media](docs/product/media/README.md) · [Product walkthrough](docs/product/walkthrough.md) · [Operator manual](docs/operator-manual.md)

---

## Technology stack

| Layer | Technology |
| --- | --- |
| Orchestration | n8n Community Edition 2.49.8 |
| Database | PostgreSQL 18.7 |
| Inference | Ollama + qwen3:8b (pinned digest) |
| CRM | EspoCRM 10.0.11 + MariaDB 11.8.10 (optional) |
| Operator UI | FastAPI + React |
| Packaging | Docker Compose with pinned images |

Release metadata: [`release/phase-7c-release-manifest.json`](release/phase-7c-release-manifest.json)

---

## Security and reliability

- Privilege-separated database roles and scoped CRM claims
- Untrusted-text / trust-boundary controls for email, sales and invoices
- CRM lease reclaim and duplicate-intake protections under evaluation fixtures
- Release backup tooling with disposable verification
- Documented operational recovery procedures
- Guards against destructive operational volume teardown

[Security checklist](docs/security-deployment-checklist.md) · [Troubleshooting](docs/troubleshooting-guide.md) · [Backup and recovery](docs/backup-and-recovery.md)

---

## Installation and configuration

> Follow the full [deployment guide](docs/deployment-guide.md). Clean-machine installation should be verified on the target host before production use.

```powershell
.\scripts\init-secrets.ps1
docker compose up -d postgres n8n ollama
docker compose --profile crm up -d
docker compose --profile dashboard up -d --build dashboard
.\scripts\apply-nexus-ops-migrations.ps1
.\scripts\init-ollama.ps1
.\scripts\init-dashboard.ps1
py -3 scripts/verify-workflow-parity.py
```

Never run `docker compose down -v` against project `nexus-ops`.

---

## Documentation

Primary navigation is task-oriented: [docs/README.md](docs/README.md)

| Area | Entry point |
| --- | --- |
| Product | [Product overview](docs/product/overview.md) |
| Install | [Deployment guide](docs/deployment-guide.md) |
| Operate | [Operator manual](docs/operator-manual.md) |
| Evaluate | [Performance evaluation](docs/evaluation.md) |
| Engineering archive | [Engineering reference](docs/engineering/README.md) |

---

## Performance and evaluation

Evaluation uses frozen synthetic holdouts and fixture matrices with explicit denominators. These are engineering measurements, not customer production outcomes.

| Area | Result | Scope |
| --- | --- | --- |
| Email classification | 100% label accuracy | Synthetic holdout n=120 |
| Automatic routing | 62.5% coverage; 100% accuracy on 75 automatic routes | Same holdout |
| Invoice reconciliation | 15/15; 0 critical false accepts | Separate fixture matrix |
| Invoice extraction | 47.5% exact overall; scanned bucket 0% (n=8) | Holdout scored n=40 |
| Sales decisions | 88.3% qualification/CRM; 45% strict exact | Holdout n=60 |
| Support | 87.3% category; 100% priority on scored cases | Holdout n=60 |
| Email warm latency | p50 1173 ms / p95 1327 ms | Direct inference path |

Full report: [Technical evaluation](docs/phase-7b-final-evaluation.md)

Commercial planning calculator outputs are illustrative and are **not** established customer ROI ([commercial impact](docs/phase-7b-4-commercial-impact.md)).

---

## Copyright and third-party notices

Original NEXUS OPS code is copyright © 2026 Ibrahem Ali. All rights reserved. See [`COPYRIGHT`](COPYRIGHT). This publication does **not** grant an open-source license (MIT, Apache, GPL, AGPL or otherwise).

Third-party runtime components (including n8n, PostgreSQL, Ollama, EspoCRM, MariaDB and dashboard libraries) remain owned by their respective copyright holders. See [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

## Verification evidence

Independent verification is split deliberately so badges and reports cannot be mistaken for production readiness, security certification or customer validation.

| Lane | What it proves | Where it runs |
| --- | --- | --- |
| **A — Standard CI** | Static validation, unit/contract tests, workflow graph, dashboard build/`tsc`/backend compile, packaging sanitization, Docker builds, secret scans, advisory npm/Trivy | GitHub-hosted `ubuntu-latest` (`.github/workflows/ci-verify.yml`) |
| **B — Linux IQ** | Disposable install: packaging, secrets init, Postgres, migrations, invariants, bootstrap, n8n/EspoCRM/dashboard health — **without** pulling `qwen3:8b` | GitHub-hosted Linux (`.github/workflows/ci-linux-iq.yml`) |
| **C — Reference-model acceptance** | Native n8n + Ollama `qwen3:8b` business acceptance | Suitable GPU/local greenfield hardware; not claimed as free-runner proof |

**Phase 9C native acceptance (44/44)** is committed historical evidence from the isolated greenfield host. It is **not** presented as a GitHub-hosted execution result unless a GitHub job with provenance label `github_hosted` actually reproduces it. Gmail/Telegram remain simulated or inactive in that suite; EspoCRM HTTP was exercised for real.

Reproduction (local greenfield):

```powershell
py -3 scripts/run_phase_9c_acceptance.py
py -3 scripts/ci/run_static_checks.py
py -3 scripts/ci/run_unit_checks.py
py -3 scripts/ci/run_security_checks.py
```

Details: [Phase 9D CI/CD verification](docs/phase-9d-ci-cd-verification.md) · [Phase 9C acceptance](docs/phase-9c-end-to-end-acceptance.md)

## Phase 9E / 9E.1 security and reliability (current)

| Item | Status |
| --- | --- |
| Dashboard OpenSSL remediation | **3.5.10-1~deb13u1** — CVE-2026-107494 and CVE-2026-124709 cleared from remediationscan |
| Residual Trivy HIGH findings | **47 rows / 11 unique CVEs** retained and classified — **not suppressed** |
| 15-minute reliability preflight | Measured on isolated greenfield (~900 s) |
| Four-hour sustained soak | **Incomplete** (deferred; needs ≥4 GiB free host RAM with co-resident stacks) |
| Full-stack disposable DR | **Incomplete** (postgres-only greenfield restore measured; CRM/n8n/dashboard stack not) |
| Production readiness | **Not claimed** |

Docs: [phase-9e1-security-remediation](docs/phase-9e1-security-remediation.md) · [phase-9e-reliability-qualification](docs/phase-9e-reliability-qualification.md) · [phase-9e-customer-exposure-readiness](docs/phase-9e-customer-exposure-readiness.md) · [phase-9e-disaster-recovery](docs/phase-9e-disaster-recovery.md)

## Current limitations

- Scanned invoice extraction quality remains limited.
- Sales strict field match is brittle relative to decision accuracy.
- Human-rated support draft quality is unmeasured.
- External Gmail / Telegram / live CRM write paths are inactive in the documented localhost posture and are not claimed as verified production integrations.
- Broader production requirements (TLS, remote access, image advisories, off-host backup custody, multi-operator governance) remain open.
- Free GitHub-hosted runners do not provide NVIDIA GPUs; warm CPU inference for `qwen3:8b` was measured ~151s and is not interactive-capable.
- Sustained four-hour reliability and full-stack disaster-recovery qualification remain incomplete (see Phase 9E disclosures above).
- After publication, treat CI Verify / CI Linux IQ badges as GitHub-hosted evidence only when those workflows are green on `main` (see [phase-9d-ci-cd-verification.md](docs/phase-9d-ci-cd-verification.md) for recorded run URLs).

---

## Repository layout

```text
dashboard/     Operations UI and API
database/      Initialization and migrations
workflows/     Versioned n8n workflow exports
eval/          Evaluation datasets, runners and results
docs/          Product and engineering documentation
release/       Release metadata and public-packaging materials
scripts/       Operational and verification helpers
tests/         Automated verification
```
