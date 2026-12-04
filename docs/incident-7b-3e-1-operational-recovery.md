# Incident R3/R4 — operational restoration and reconciliation

**Base commit:** `bde68de`  
**Backup:** `20261203T130758Z-15fee7cc` (checksum-verified)  
**Runner:** `scripts/incident_r3_operational_restore.ps1`  
**Evidence:** `eval/results/incident-r3-operational-recovery.json`  
**Phase 7B:** remains **suspended** — operational incident **closed** in `docs/incident-7b-3e-1-closure.md` (R5/R6); product work requires separate sign-off.

## 1. Pre-recovery gates (executed)

| Gate | Result |
|------|--------|
| `docker_resource_guard.py audit-scripts` | pass |
| `tests/test_docker_resource_guard.py` | 5/5 pass |
| Backup manifest + SHA-256 | pass |
| Current `N8N_ENCRYPTION_KEY` present (not replaced from backup `environment`) | pass |

No `docker compose down -v`, volume prune, or EspoCRM SQL restore was performed.

## 2. Restoration sequence (actual)

1. `docker compose stop n8n` (and dashboard when present).
2. Terminate DB sessions; **`DROP DATABASE` / `CREATE DATABASE`** on operational volume (replaces empty post-incident DB).
3. `pg_restore` from `postgres.dump` into `n8n` database (**roles.sql skipped** — cluster roles already exist; passwords reconciled from current `.env` / `.dashboard-local/`).
4. `tar` extract `n8n-files.tar.gz` → `nexus-ops-n8n-data` volume.
5. `ALTER ROLE` passwords: `POSTGRES_NON_ROOT_USER`, `NEXUS_OPS_DB_ROLE`, `nexus_dashboard`, `nexus_dashboard_action`.
6. `docker compose up` postgres, n8n, ollama, CRM profile, dashboard.
7. `apply-nexus-ops-migrations.ps1` → applied **057–059** (ledger through **059**).
8. Workflow node sync from exports: invoice, email intake (7B.3B boundaries), email classification subprocess, sales lead processing.
9. `verify-workflow-parity.py` → **all parity**.

**Not restored:** EspoCRM MariaDB/file volumes (operational records preserved).

## 3. Recovered data counts (operational DB)

| Metric | Rehearsal | Operational |
|--------|-----------|-------------|
| Invoices | 105 | **105** |
| Approvals | 38 | **38** |
| Notification outbox | 57 | **57** |
| Executions | 1997 | **1997** |
| Native workflows | 78 | **78** |
| Credentials | 4 | **4** |
| Historical pending (≤64) | 42 | **42** |
| Digest | `f49fd8d…` | **match** |
| Floors | 163 / 334 | **163 / 334** |
| Live gate | closed | **closed** (`live_enabled=false`) |
| Migrations | 056 → 059 after replay | **059** |

## 4. Credential reconciliation

- **Preserved:** current `.env` (including `N8N_ENCRYPTION_KEY`).
- **Reconciled:** PostgreSQL role passwords from current protected config after restore (not backup `environment` file).
- **n8n decrypt test:** `Successfully exported 4 credentials` (no payload captured).
- **Provider credentials:** Gmail/Telegram/EspoCRM OAuth **not** revoked or reconnected (per restriction).
- **Manual if needed:** if a provider token was rotated after 13:08Z backup, re-authenticate in n8n UI only when explicitly authorized (not done in R3/R4).

## 5. Workflow synchronization

| ID | Change |
|----|--------|
| `mQY0O3HhkFk2mtfG` | 7B.3C.1 trust boundary via export sync |
| `I724WXSqjLtgj8KI` | 7B.3B `phase-7b-3b-boundaries-v1` email intake |
| `d985mCyNw8uhthna` | classification subprocess (7B.3B) |
| `wLLm0dai2wxod7tN` | sales lead processing (7B.3A alignment) |

External / scheduled workflows remain **inactive** (Gmail ingestion, Telegram dispatch/polling, CRM job, SLA monitors — per parity + 7A invariants).

## 6. Ollama model

**Required digest:** `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`

Operational cache was empty post-incident. **`ollama pull qwen3:8b` completed** without starting a duplicate pull. Manifest digest verified via `http://ollama:11434/api/tags` from the n8n container (**normalized match** to the digest above). Single billing classification **structured-output smoke** from n8n succeeded (~40s cold path).

Two concurrent `ollama pull` PIDs were observed mid-recovery; both finished before verification. No substitute model was used.

`OLLAMA_NUM_PARALLEL=1` and `OLLAMA_KEEP_ALIVE=10m` unchanged in compose.

## 7. Service health (post-restore)

| Service | Status at recovery |
|---------|-------------------|
| postgres | healthy |
| n8n | healthy |
| ollama | healthy (container); **model pull may be in progress** |
| espocrm-db / espocrm / daemon | healthy (unchanged data) |
| dashboard | **healthy** — `scripts/incident_r3_dashboard_roles.ps1` restored **LOGIN** + passwords from `.dashboard-local/runtime/`; `http://127.0.0.1:5690/healthz` **200** |

## 8. Regression verification

| Suite | Result |
|-------|--------|
| `tests/phase-7a-invariants.sql` | **pass** |
| `scripts/verify-phase-7a.ps1` (migration atomic skipped) | **pass** — SQL regressions, dashboard privilege/smoke, 23/23 workflow **parity** |
| `tests/phase-6a-dashboard-privileges.py` | **pass** |
| `tests/phase-6a-dashboard-smoke.ps1` | **pass** |
| Invoice + trust unit tests | **9/9 pass** |
| Workflow parity | **all parity** |

### Dashboard authentication (post-restore)

`pg_restore` left `nexus_dashboard` / `nexus_dashboard_action` with **`Cannot login`** (not a host/password mismatch alone). `scripts/incident_r3_dashboard_roles.ps1` applies `ALTER ROLE … WITH LOGIN PASSWORD` from `.dashboard-local/runtime/` only (no `.env` overwrite).

## 9. Limitations / permanent loss

- Any PostgreSQL/n8n changes **after backup 13:08Z** and **before** volume incident (~20:42Z) are **not** in the bundle.
- Ollama blob cache was not in release backup — must re-pull and verify digest.
- Execution IDs after backup time window may be missing (no fictitious history inserted).

## 10. Manual actions remaining

1. **Authenticated Cursor n8n MCP:** `user-n8n` MCP calls timed out in this session. Unauthenticated POST to `http://127.0.0.1:5679/mcp-server/http` should return **401** when the server is up. Configure `NEXUS_OPS_N8N_MCP_TOKEN` locally per [Phase 7A continuation](phase-7a-continuation.md) before relying on MCP tools.
2. Optional: new **release backup** after verification (`python scripts/release-backup.py backup`).
3. **Incident closure review** before resuming Phase 7B (still **suspended**).

## Reproduction

```powershell
.\scripts\incident_r3_operational_restore.ps1 -BackupId 20261203T130758Z-15fee7cc
# After Ollama pull completes:
docker compose exec -T ollama ollama show qwen3:8b --verbose
Get-Content tests\phase-7a-invariants.sql -Raw | docker compose exec -T postgres psql -U nexus_admin -d n8n -f -
```