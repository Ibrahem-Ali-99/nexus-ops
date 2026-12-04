# Phase 9B — Greenfield Deployment

**Status:** Isolated greenfield verification on the existing Windows Docker host  
**Classification:** **Not** independent clean-host qualification  
**Parent audit:** [phase-9a-customer-acceptance-gap-audit.md](phase-9a-customer-acceptance-gap-audit.md)

## Objective

Resolve Phase 9A independent-deployment blockers with:

- Greenfield-safe database invariants (separate from recovered-host floors 163/334)
- Reproducible n8n workflow bootstrap with dependency-graph verification
- Portable Linux-first initialization scripts (Windows parity retained)
- Isolated Compose project `nexus-ops-9b-greenfield`
- Local distributable release candidate (no public push)

## Isolation contract

| Resource | Greenfield value | Operational (untouched) |
| --- | --- | --- |
| Compose project | `nexus-ops-9b-greenfield` | `nexus-ops` |
| Compose file | `compose.greenfield-9b.yaml` | `compose.yaml` |
| Env file | `.env.9b-greenfield` | `.env` |
| Host ports | `5779` / `5780` / `5790` | `5679` / `5680` / `5690` |
| Volumes | `nexus-ops-9b-greenfield-*` | `nexus-ops-*` (no `9b-greenfield`) |
| Networks | `10.253.90/91/92.0/24` | existing nexus-ops networks |

Before every mutating Docker operation, run:

```bash
python3 scripts/docker_resource_guard.py assert-greenfield
```

Forbidden: `docker compose down -v`, volume prune, Docker Desktop/WSL restart, ATLAS/TITAN changes.

## Greenfield database initialization

Migration 045 already seeds `phase5d_orchestration_policy` floors from empty maxima as **0/0** with `live_enabled=false`.

- Recovered-host acceptance remains `tests/phase-7a-invariants.sql` (floors 163/334 + historical digest).
- Fresh-install acceptance is `tests/phase-9b-greenfield-invariants.sql` (floors 0/0, live gate closed, publishers inactive, tip ≥ 059).

Apply migrations only against the greenfield project:

```bash
python3 scripts/apply_nexus_ops_migrations_greenfield.py
# or
./scripts/apply-nexus-ops-migrations-greenfield.sh
```

## Workflow bootstrap

Inventory: `release/phase-9b-workflow-inventory.json` (23 workflows).

```bash
python3 scripts/bootstrap_n8n_workflows.py prepare
python3 scripts/bootstrap_n8n_workflows.py owner-setup
python3 scripts/bootstrap_n8n_workflows.py import   # idempotent; activeState=false
python3 scripts/bootstrap_n8n_workflows.py verify   # presence + inactive publishers + executeWorkflow graph
```

External Gmail/Telegram/CRM/SLA/monitoring publishers remain inactive by default. Credential **secrets** are not distributed; nodes retain credential **name/id references** only for operator rebinding.

Missing historical export for invoice reconciliation (`tntfnKg7zFTg6mH7`) was added as `workflows/nexus-ops-invoice-reconciliation-phase-4b.export.json` from a read-only operational graph export (sanitized).

## Portable scripts

| Script | Role |
| --- | --- |
| `scripts/init_secrets_greenfield.py` / `init-secrets-greenfield.sh` | Isolated env |
| `scripts/init-dashboard.sh` | Linux dashboard secrets |
| `scripts/verify-ollama.sh` | Project-label Ollama verify (no fixed container name) |
| `scripts/apply_nexus_ops_migrations_greenfield.py` | Greenfield migrations |
| `scripts/bootstrap_n8n_workflows.py` | Prepare/import/verify |
| `scripts/run_phase_9b_iq.py` / `run-phase-9b-iq.sh` | IQ runner |
| `scripts/package_phase_9b_release.py` | Local RC |

## Release candidate

```bash
python3 scripts/package_phase_9b_release.py
```

Output: `release/phase-9b-candidate/` (local only; not pushed). Workflow JSON is sanitized for `@gmail.com` on copy.

## CPU inference

Optional overlay: `compose.greenfield-9b.cpu.yaml` (same `qwen3:8b`). Measurement evidence: `docs/phase-9b-cpu-inference-feasibility.md` and `eval/results/phase-9b-cpu-inference.json`. GPU remains the reference configuration.

## Installation qualification evidence

See [phase-9b-installation-qualification.md](phase-9b-installation-qualification.md) and `eval/results/phase-9b-installation-qualification.json` (`ok: true` for isolated greenfield).

Native smoke evidence: `eval/results/phase-9b-native-smoke.json`.  
CPU feasibility: [phase-9b-cpu-inference-feasibility.md](phase-9b-cpu-inference-feasibility.md).

### Stop greenfield (safe)

```bash
python3 scripts/docker_resource_guard.py assert-greenfield
docker compose --project-name nexus-ops-9b-greenfield --env-file .env.9b-greenfield -f compose.greenfield-9b.yaml stop
# Optional container remove WITHOUT volumes:
docker compose --project-name nexus-ops-9b-greenfield --env-file .env.9b-greenfield -f compose.greenfield-9b.yaml rm -f
```

Never run `down -v` against operational `nexus-ops`. Greenfield volume removal, if ever needed, must pass `docker_resource_guard.assert_safe_volume_remove` for `nexus-ops-9b-greenfield-*` names only.
