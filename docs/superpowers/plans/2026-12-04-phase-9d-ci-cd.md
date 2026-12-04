# Phase 9D CI/CD Implementation Plan

> **For agentic workers:** Executed in-session from the approved Phase 9D brief.

**Goal:** Author CI workflows, disposable Linux IQ, acceptance provenance bridge, sanitized candidate, and docs; commit locally; stop at publication approval.

**Architecture:** Tiered GitHub Actions + `scripts/ci/*` runners + `compose.ci-iq.yaml` + extended Docker guard.

**Tech Stack:** GitHub Actions, Python 3.12, Node 22, Docker Compose/Buildx.

## Global Constraints

- Never mutate operational `nexus-ops` / ATLAS / TITAN
- No Docker Desktop/WSL restart; no purchases; no self-hosted public runner
- Do not claim GitHub-hosted pass until Actions run on GitHub
- Do not push publicly without authorization
