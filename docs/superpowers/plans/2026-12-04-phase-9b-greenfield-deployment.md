# Phase 9B Greenfield Deployment Implementation Plan

> **For agentic workers:** Execute task-by-task. Isolation before mutation.

**Goal:** Prove isolated greenfield install of NEXUS OPS with greenfield-safe invariants, workflow bootstrap, portable scripts, local RC, and IQ evidence — without touching operational `nexus-ops`.

**Architecture:** Dedicated Compose project `nexus-ops-9b-greenfield` with unique volumes/ports; guard-enforced isolation; greenfield invariant SQL separate from recovered-host 7A invariants; CLI workflow import after owner bootstrap; optional CPU Ollama overlay for measurement only.

**Tech Stack:** Docker Compose, PostgreSQL migrations, n8n 2.49.8 CLI import, Python/Bash IQ runners.

## Global Constraints

- Never mutate operational `nexus-ops`, ATLAS, TITAN
- Never `down -v` / prune / Docker Desktop restart
- No purchases; no public push
- Classify IQ as isolated greenfield, not clean-host
- External publishers remain inactive by default
- Same model `qwen3:8b` for CPU feasibility

## Tasks

1. Extend `docker_resource_guard.py` + tests for greenfield allowlist; capture baseline JSON
2. Add `compose.greenfield-9b.yaml` + `compose.greenfield-9b.cpu.yaml` + env template
3. Add greenfield invariants SQL + project-aware migration/apply helpers
4. Add workflow inventory manifest + bootstrap importer + graph verifier
5. Add Linux-first init/IQ scripts (`init-dashboard.sh`, `verify-ollama.sh`, `run-phase-9b-iq.sh`)
6. Package local release candidate from distributable allowlist + PII scan
7. Run isolated IQ (GPU path) + CPU measurement; write result JSON
8. Write Phase 9B docs; update deployment guide verification table; commit locally
