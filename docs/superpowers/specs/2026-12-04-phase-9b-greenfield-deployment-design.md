# Phase 9B Greenfield Deployment Design

**Date:** 2026-12-04  
**Status:** Approved (Approach A — isolated greenfield on existing Windows host)  
**Classification of IQ:** Isolated greenfield verification — **not** independent clean-host qualification

## Goal

Resolve Phase 9A independent-deployment blockers by providing greenfield-safe invariants, workflow bootstrap, portable scripts, a local release candidate, CPU feasibility measurement, and reproducible IQ evidence — without touching operational `nexus-ops`, ATLAS, or TITAN.

## Isolation

- Compose file: `compose.greenfield-9b.yaml`
- Project: `nexus-ops-9b-greenfield`
- Volumes/networks/ports/env: exclusively `9b-greenfield` prefixed; host ports `5779`/`5780`/`5790`
- Guard: extend `docker_resource_guard.py` before every mutating Docker op
- Baseline: read-only capture of operational containers/volumes before and after
- Teardown: guarded `compose stop` + `rm -f` only; never `down -v` on operational; greenfield volume remove only via allowlisted names

## Database

- Keep historical `tests/phase-7a-invariants.sql` (floors 163/334, digest) for recovered hosts
- Add `tests/phase-9b-greenfield-invariants.sql` for empty installs (floors 0/0, live gate closed, no recovered digests)
- Migration tip remains 059 unless a non-weakening additive migration is required for greenfield helpers
- Apply migrations via project-aware scripts against greenfield compose only

## Workflow bootstrap

- Manifest of required workflows + inactive publishers + executeWorkflow dependency graph
- Importer sanitizes personal mailboxes, strips credential secrets, imports idempotently, leaves publishers inactive
- Parity/graph verification after import (not mere count)

## CPU feasibility

- Optional overlay disabling GPU for Ollama; same `qwen3:8b` model
- Measure RAM, load time, warm latency; document if impractical
- GPU remains reference; no paid APIs; no smaller model substitution

## Release candidate

- Local package from allowlisted distributable files only (extend `package-public-release.py` / sibling)
- No push; secret/PII scan required

## Explicit non-claims

- Not independent clean-host IQ
- Not production readiness
- Not customer-facing hosting (Phase 9E+)
