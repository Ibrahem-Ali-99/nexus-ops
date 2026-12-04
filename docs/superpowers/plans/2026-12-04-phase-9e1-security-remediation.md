# Phase 9E.1 Security Remediation Implementation Plan

> **For agentic workers:** Verify against vendor advisories; do not suppress findings.

**Goal:** Clear OpenSSL customer-exposure blockers (`CVE-2026-107494`, `CVE-2026-124709`) via smallest Debian package / base-image upgrade; rebuild+Trivy on isolated greenfield resources; regress security/functional checks; document residual risk and deferred 4h soak.

**Architecture:** Patch `dashboard/Dockerfile` (and release candidate copy) to install OpenSSL ≥ 3.5.10; rebuild only greenfield dashboard image; scan; re-run 9E security analyzer + targeted regression.

**Tech Stack:** Debian trixie `python:3.12-slim-trixie`, apt openssl/libssl3t64, Trivy, greenfield compose.

## Constraints

- No Docker Desktop/WSL restart; no ops mutation; no purchases; no public expose; no 9F; local commit only.
- Do not suppress Trivy findings.
- Four-hour soak remains incomplete; document resources to finish.

---

### Task 1: Authoritative CVE verification artifact

- [x] Record vendor severity, affected versions, fixed versions, exploit preconditions (QUIC)
- [x] Record installed `3.5.9-1~deb13u1` vs fixed `3.5.10`
- [x] Write `eval/results/phase-9e1-cve-verification.json`

### Task 2: Smallest remediation in Dockerfile

- [x] Prefer `apt-get install/upgrade` pinning openssl packages ≥ 3.5.10 on existing base digest
- [x] If unavailable, refresh `python:3.12-slim-trixie` digest that ships 3.5.10+
- [x] Mirror change into `release/phase-9d-candidate/dashboard/Dockerfile` for sanitized package

### Task 3: Isolated rebuild + Trivy

- [x] Build tagged `nexus-ops-9b-greenfield-dashboard:9e1` (or recreate greenfield dashboard only)
- [x] Trivy HIGH/CRITICAL JSON → `eval/results/phase-9e1-trivy-dashboard.json`
- [x] Re-run analysis classifier → before/after counts

### Task 4: Regression + docs + commit

- [x] Greenfield dashboard health + security runner (or focused subset)
- [x] Docs: `docs/phase-9e1-security-remediation.md`, update exposure readiness
- [x] Sanitized release notes/manifest snippet
- [x] Local commit; stop
