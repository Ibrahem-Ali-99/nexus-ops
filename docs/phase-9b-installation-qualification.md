# Phase 9B — Installation Qualification Record

**Classification:** Isolated greenfield verification on the existing Windows Docker host  
**Independent clean-host qualification:** **Not achieved** (outstanding for later CI/external Linux)

## Environment

| Field | Value |
| --- | --- |
| Host | Existing Windows Docker Desktop host (shared with operational NEXUS OPS) |
| Project | `nexus-ops-9b-greenfield` |
| Compose | `compose.greenfield-9b.yaml` |
| Env | `.env.9b-greenfield` (gitignored) |
| Ports | n8n `127.0.0.1:5779`, EspoCRM `127.0.0.1:5780`, dashboard `127.0.0.1:5790` |
| Networks | Explicit IPAM `10.253.90/91/92.0/24` (avoids default pool exhaustion) |
| Git HEAD at IQ resume | `c692daa` (Phase 9A docs); implementation committed after this record |
| Machine-readable result | `eval/results/phase-9b-installation-qualification.json` |

## Commands exercised (summary)

1. `python scripts/docker_resource_guard.py assert-greenfield` / `baseline`
2. `python scripts/init_secrets_greenfield.py`
3. `python scripts/bootstrap_n8n_workflows.py prepare`
4. `docker compose --project-name nexus-ops-9b-greenfield --env-file .env.9b-greenfield -f compose.greenfield-9b.yaml --profile crm up -d --build`
5. `python scripts/apply_nexus_ops_migrations_greenfield.py` → tip **59**
6. Dashboard secrets under `.dashboard-local-9b/` then `--profile dashboard up -d`
7. `bootstrap_n8n_workflows.py owner-setup|import|import|verify` → **23/23**, graph resolved, all inactive
8. Model availability: `qwen3:8b` id `500a1f067a9f` (seeded into greenfield volume via read-only copy from operational model volume after pull stalled; same digest)
9. `tests/phase-9b-greenfield-invariants.sql` → pass (floors **0/0**, live gate closed)
10. HTTP health: n8n/dashboard/EspoCRM **200**
11. Native smoke: temporary stop of **greenfield** n8n only → `compose run --entrypoint n8n n8n execute --id=NxOpsPh7ADoc` → **exit 0** (`eval/results/phase-9b-native-smoke.json`)
12. CPU feasibility probe recorded separately

## Results

| Check | Result |
| --- | --- |
| Isolation / operational volumes unchanged | **Pass** |
| Migrations tip 059 on empty DB | **Pass** |
| Greenfield invariants (not 163/334) | **Pass** |
| Workflow import 23 + dependency graph | **Pass** |
| External publishers inactive | **Pass** |
| Dashboard auth health | **Pass** (`/healthz` ready) |
| EspoCRM init | **Pass** |
| Local inference available (GPU path) | **Pass** |
| Native workflow smoke | **Pass** (after CLI workaround) |
| Independent clean-host IQ | **Not claimed** |
| IQ overall (`phase-9b-installation-qualification.json`) | **ok: true** |

### Duration / manual steps

- Successful resume IQ wall time ≈ **240 s** after stack already up (full first boot longer due to image builds + network IPAM fix + model seed).
- Manual interventions: explicit IPAM after default subnet exhaustion; RO model volume seed after slow pull; temporary greenfield n8n stop for CLI execute; IQ resume after dashboard secret ordering fix.

## Operational preservation

Before/after baselines: `eval/results/phase-9b-operational-baseline-before.json`, `...-after.json`.  
Operational containers remained healthy throughout; `operational_volumes_unchanged: true`.

## Remaining deployment blockers

1. Independent clean-host / blank Linux IQ still required (Phase 9C+).
2. `n8n execute` cannot run against a live main process (Task Broker port conflict) — document CLI `run --entrypoint` procedure.
3. Busy Docker hosts may need explicit Compose IPAM.
4. CPU inference for `qwen3:8b` measured as **impractical** for interactive demos (warm ~151 s; see CPU doc).
5. Credential binding for Gmail/Telegram/EspoCRM remains operator UI work (safe defaults: inactive).
