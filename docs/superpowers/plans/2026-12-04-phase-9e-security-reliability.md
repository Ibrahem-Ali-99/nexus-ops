# Phase 9E Security and Reliability Implementation Plan

> **For agentic workers:** Implement task-by-task. Prefer verification evidence over claims.

**Goal:** Produce measurable security, soak/reliability, failure-recovery, and disposable disaster-recovery evidence against isolated `nexus-ops-9b-greenfield` without touching operational infrastructure.

**Architecture:** Four guarded Python runners + four docs + machine-readable/JUnit/HTML results. Trivy HIGH findings analyzed individually/by package. Soak gated by 15-minute preflight and host abort monitors.

**Tech Stack:** Python 3.12+, Docker Compose (guarded), existing greenfield env, Node contract tests, FastAPI dashboard HTTP.

## Global Constraints

- Project: `nexus-ops-9b-greenfield` only for live exercises; DR restore uses disposable `nexus-ops-dr-*` / `nexus-ops-9e-dr-*` names.
- Never restart Docker Desktop/WSL; never mutate operational `nexus-ops` volumes.
- Capture operational baselines before/after.
- Do not suppress Trivy/security findings.
- Commit locally; do not publish; do not start Phase 9F.

---

### Task 1: Trivy analysis artifact + security runner skeleton

**Files:**
- Create: `scripts/ci/analyze_phase_9e_trivy.py`
- Create: `scripts/ci/run_phase_9e_security.py`
- Create: `eval/results/phase-9e-trivy-analysis.json`

- [x] Ingest `phase-9d-trivy-dashboard.json` (or re-run advisory scan if local file present)
- [x] Group by CVE family; classify each unique CVE for loopback non-root dashboard
- [x] Run dashboard auth probes against greenfield `:5790`
- [x] Run Node untrusted-text + invoice trust tests
- [x] Emit JSON + JUnit + HTML

### Task 2: Failure recovery + disaster recovery runners

**Files:**
- Create: `scripts/ci/run_phase_9e_failure_recovery.py`
- Create: `scripts/ci/run_phase_9e_disaster_recovery.py`
- Modify: `scripts/docker_resource_guard.py` if DR allowlist needed

- [x] Controlled stop/start of greenfield services; measure recovery
- [x] Greenfield-scoped backup using compose project overrides
- [x] Restore into disposable containers only; verify checksums / basic integrity

### Task 3: Reliability runner with preflight + abort thresholds

**Files:**
- Create: `scripts/ci/run_phase_9e_reliability.py`

- [x] Define thresholds (free RAM, restart delta, foreign project CPU)
- [x] 15-minute preflight; authorize or abort 4-hour soak
- [x] Record throughput/latency/resource samples

### Task 4: Docs + commit

**Files:**
- Create: `docs/phase-9e-security-qualification.md`
- Create: `docs/phase-9e-reliability-qualification.md`
- Create: `docs/phase-9e-disaster-recovery.md`
- Create: `docs/phase-9e-customer-exposure-readiness.md`

- [x] Document findings, soak outcome, recovery times, blockers
- [x] Local professional commit; stop
