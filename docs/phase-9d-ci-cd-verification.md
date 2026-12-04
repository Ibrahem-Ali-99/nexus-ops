# Phase 9D — CI/CD and Independent Verification

**Status:** Public GitHub-hosted CI Verify and Linux IQ succeeded on 2026-12-04 (see run URLs below). Full reference-model (Class C) acceptance remains deferred.  
**Source baseline:** Phase 9A–9C through commit `e4bb1ac`

## Objectives

Provide professional, reproducible verification that:

- Separates free-runner checks from GPU/reference-model acceptance
- Reuses existing verifiers rather than inventing parallel suites
- Preserves operational isolation (no personal self-hosted runner; no operational mutation)
- Labels historical Phase 9C 44/44 evidence honestly

## Verification tiers

### A — Standard CI (no GPU)

Workflow: `.github/workflows/ci-verify.yml`

| Job | Mechanism |
| --- | --- |
| Static | `scripts/ci/run_static_checks.py` (Python compile, compose config, workflow JSON, docs verifier) |
| Unit | `scripts/ci/run_unit_checks.py` (guard unittest, commercial calculator, selected `node --test`) |
| Workflow graph | `scripts/ci/validate_workflow_graph.py` |
| Dashboard | `npm ci` + `npm run build` (`tsc --noEmit`), `py_compile` backend, advisory `npm audit` |
| Security | `scripts/ci/run_security_checks.py` (+ git blob audit, advisory npm/pip audit) |
| Packaging | `scripts/package_phase_9d_release.py` with personal-mail empty assertion |
| Docker build | Buildx builds for `Dockerfile.n8n`, `Dockerfile.espocrm`, `dashboard/Dockerfile` (push: false) + advisory Trivy |
| Acceptance historical | Uploads committed Phase 9C reports as **historical** artifacts |

### B — CPU-compatible / disposable Linux IQ

Workflow: `.github/workflows/ci-linux-iq.yml`  
Project: `nexus-ops-9d-ci` via `compose.ci-iq.yaml`  
Runner: `scripts/ci/run_linux_iq.py` (default = full; `--quick` for Postgres-only local smoke)

Verifies (full mode): release packaging, env init, compose config, Postgres, migrations (tip ≥ 059), greenfield-style invariants, workflow bootstrap prepare (idempotent), workflow graph validation, n8n container build/health, EspoCRM profile init/HTTP, dashboard init/availability, `docker system df` resource note, exact command list in JSON.

**Excluded:** Ollama service (profile `inference`), `qwen3:8b` pull, personal model volumes, operational backups.

### C — Reference-model acceptance

Workflow: `.github/workflows/ci-acceptance-full.yml` (manual)  
Full native + `qwen3:8b` acceptance requires suitable hardware. Free `ubuntu-latest` has **no NVIDIA GPU**. Phase 9B measured ~151 s warm CPU inference — not interactive-capable. Smaller-model substitution is **forbidden** as equivalent acceptance.

Controlled substitutes may appear only when explicitly labeled (Phase 9C Telegram/Gmail substitutes; CI `infra`/`logic` modes).

## GitHub-hosted runner facts (official docs)

Source: [GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) / billing docs (queried 2026-12-04).

| Item | Public repo `ubuntu-latest` | Notes |
| --- | --- | --- |
| CPU / RAM / SSD | 4 vCPU / 16 GB / 14 GB | `ubuntu-slim` is 1 vCPU / 5 GB |
| Job time limit | 6 hours | Workflows set lower `timeout-minutes` |
| Cost | Free unlimited for public standard runners | Self-hosted also free of Actions minutes; not used here |
| GPU | Not on standard runners | Paid larger GPU runners (e.g. Tesla T4) explicitly out of scope |

## Phase 9C integration

| Mode | Command | Claim |
| --- | --- | --- |
| historical | `python scripts/ci/run_acceptance_ci.py --mode historical` | Surfaces committed 44/44 as local evidence |
| infra / logic | `run_phase_9c_acceptance.py --mode …` | Subset; requires live disposable stack |
| full | Manual / local GPU greenfield | Reference acceptance |

Reports: JSON, JUnit XML, HTML under `eval/results/phase-9c-*` plus `phase-9d-acceptance-ci.json`. Job summaries must state provenance.

## Security policy

| Severity | Action |
| --- | --- |
| Secret markers / personal mailbox hits in scanned tree | **Fail CI** |
| Missing workflow `permissions:` or `pull_request_target` | **Fail CI** |
| Dependency/container CVE scanners | Advisory unless CRITICAL policy configured later |
| Exceptions | `CHANGE_ME_` placeholders; synthetic `@example.invalid` / lab domains |

Do not silently suppress findings — record exceptions in `phase-9d-security-checks.json`.

## GitHub-hosted evidence (public repository)

Public repo: https://github.com/Ibrahem-Ali-99/nexus-ops  
Public tip at verification: `5e0398e` lineage culminating in dashboard IQ fix commit on `main`.

| Workflow | Result | Duration (wall) | URL |
| --- | --- | --- | --- |
| CI Verify | success | ~3m27s | https://github.com/Ibrahem-Ali-99/nexus-ops/actions/runs/47378247201 |
| CI Linux IQ | success | ~3m57s job / ~4m wall | https://github.com/Ibrahem-Ali-99/nexus-ops/actions/runs/47378247025 |

Downloadable artifacts from those runs include `phase-9d-static-checks`, `phase-9d-unit-checks`, `phase-9d-security-checks`, `phase-9d-workflow-graph`, `phase-9d-npm-audit`, `phase-9d-trivy-dashboard`, `phase-9d-release-candidate-manifest`, `phase-9c-acceptance-historical`, and `phase-9d-linux-iq`.

Phase 9C **44/44** remains **historical local greenfield** evidence uploaded by the historical job — not a GitHub-hosted reproduction of native reference-model acceptance.

## Local validation performed in Phase 9D authoring

See `eval/results/phase-9d-*.json` produced during local runs. Local packaging/smoke results are distinct from the GitHub-hosted runs above.

## Operational preservation

- Guard allowlists `nexus-ops-9d-ci` only for CI disposable resources
- No Docker Desktop / WSL restart
- No operational compose `down -v`
- No self-hosted runner on the personal computer
- No purchases / public exposure of local services

## Related

- [phase-9d-release-publication-plan.md](phase-9d-release-publication-plan.md)
- [phase-9c-end-to-end-acceptance.md](phase-9c-end-to-end-acceptance.md)
- [phase-9b-cpu-inference-feasibility.md](phase-9b-cpu-inference-feasibility.md)
