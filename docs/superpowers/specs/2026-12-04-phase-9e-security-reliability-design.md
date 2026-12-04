# Phase 9E — Security and Operational Reliability Qualification (Design)

**Status:** Approved (Approach C)  
**Date:** 2026-12-04  
**Baseline:** Phase 9A–9D through public GitHub verification; isolated stack `nexus-ops-9b-greenfield`

## Decisions (locked)

- Reuse isolated 9B greenfield for security, reliability, and controlled failure recovery.
- Preserve 9B/9C evidence before mutating isolated state (baselines + snapshot markers).
- Backup restore only into separately isolated disposable resources (`nexus-ops-dr-*` / `nexus-ops-9e-dr-*`), never over operational or greenfield volumes.
- 15-minute soak preflight with measurable abort thresholds before authorizing a 4-hour soak.
- Stop soak if operational NEXUS OPS, ATLAS, TITAN, or Forge shows contention/degradation.
- Investigate all 53 HIGH Trivy findings by package/CVE; do not suppress for a green report.
- No purchases, public exposure, Docker Desktop/WSL restarts, or operational mutations.
- If 4-hour soak cannot run safely, report actual duration and mark sustained reliability incomplete.

## Architecture

Four Python runners under `scripts/ci/` plus four docs under `docs/phase-9e-*.md`:

| Runner | Target | Output |
| --- | --- | --- |
| `run_phase_9e_security.py` | Greenfield + static analysis | `eval/results/phase-9e-security-*.json` (+ junit/html) |
| `run_phase_9e_reliability.py` | Greenfield traffic + host monitors | `eval/results/phase-9e-reliability-*.json` |
| `run_phase_9e_failure_recovery.py` | Greenfield controlled faults | `eval/results/phase-9e-failure-recovery.json` |
| `run_phase_9e_disaster_recovery.py` | Greenfield backup → disposable restore | `eval/results/phase-9e-disaster-recovery.json` |

All compose mutations use `docker_resource_guard` greenfield/CI/DR allowlists. Operational baselines captured before/after.

## Security scope

1. Ingest Phase 9D npm (clean) + Trivy dashboard HIGH findings; classify applicability/exploitability for loopback non-root dashboard.
2. Dashboard authz: wrong password, session cookie attributes, CSRF/origin, rate limit 429, unauthorized API without session.
3. DB privilege: `nexus_dashboard` cannot escalate / write ops tables beyond grants; admin path not exposed on host.
4. Injection: reuse untrusted-text + invoice trust boundary tests; attachment path fixtures where available.
5. Network: confirm greenfield/ops host binds remain loopback; no new public ports.
6. n8n: export inactive publishers; attempt unauthorized approval callback if harness exists; document residual.
7. Explicit non-claim: not penetration-test certified; not injection-immune.

## Reliability scope

- Preflight 15 minutes mixed synthetic traffic (DB fixture intake, dashboard health/session probes, optional native smoke).
- Abort if free RAM < threshold, operational compose restart count increases, or monitored foreign projects show sustained CPU/mem degradation.
- Full soak 4 hours only after preflight pass; otherwise incomplete classification.

## Failure recovery

Isolated stop/start (not host crash): postgres pause-equivalent via stop/start greenfield postgres; ollama stop; espocrm stop; dashboard stop; notification path simulated fail; interrupted workflow via controlled cancel if available. Measure recovery wall time and durable state.

## Disaster recovery

Backup from greenfield compose project using adapted `release-backup` patterns into `.release-backups/` with greenfield env/runtime paths. Restore into disposable Docker resources only. Measure restore seconds; verify integrity checks from existing drill where feasible.

## Customer exposure readiness (doc only)

Define restricted showcase profile vs production blockers. No public hosting in 9E.

## Non-goals

Business features; Phase 9F; publishing; weakening security assertions; claiming production readiness.
