# Incident closure — Phase 7B.3E.1 operational volume loss (R5/R6)

**Phase 7B:** **resumed under implementation freeze** (product-owner approval 2026-12-04) — see `docs/phase-7b-3e-final-integration-signoff.md`. **Incident R5/R6 closed** (operational + MCP security).  
**Final closure UTC:** 2026-12-04 (MCP PAT rotated; OAuth verified post-rotation).  
**Evidence:** `eval/results/incident-r5-r6-closure.json`, prior `incident-r3-operational-recovery.json`, `incident-r2-rehearsal.json`

## Root cause

`docker compose … down -v` ran against Compose project **`nexus-ops`**, which is shared by `compose.yaml` and `compose.integration-7b3e.yaml`. That removed **operational** named volumes (`nexus-ops-postgres-data`, `nexus-ops-n8n-data`, `nexus-ops-ollama-models`), not only disposable `espocrm-7b3e*` resources.

See `docs/incident-7b-3e-1-recovery-assessment.md` for the full evidence chain.

## Timeline (UTC)

| When | Event |
|------|--------|
| 2026-12-03 ~13:08 | Last pre-incident release backup `20261203T130758Z-15fee7cc` |
| 2026-12-03 ~20:41–20:42 | Integration closure script path triggered volume wipe; postgres/n8n/ollama volumes recreated empty |
| 2026-12-03 | Assessment (`bde68de`), R2 disposable rehearsal, R3/R4 operational restore (`7ea7b20`) |
| 2026-12-03–04 | Dashboard role LOGIN fix, Ollama re-pull, MCP (API key interim, then **OAuth**) |
| 2026-12-04 ~11:23 | Cursor **OAuth** to n8n MCP (`MCP OAuth tokens persisted` in logs); **72** tools / **3** resources |
| 2026-12-04 ~11:24–11:26 | Brief `127.0.0.1` MCP URL churn cleared OAuth; remediated by restoring **`localhost`** only and re-consent |
| 2026-12-04 post-reconnect | Native `get_instance_context` / `search_workflows` **pass** (OAuth unchanged); **72** tools / **3** resources in UI |
| 2026-12-04 post-closure | Removed interim `NEXUS_OPS_N8N_MCP_TOKEN` User env; **no** `supergateway` in `~/.cursor/mcp.json` |
| 2026-12-04 ~09:19 | Post-recovery release backup `20261204T091926Z-1f2519a2` + disposable verify |
| 2026-12-04 final | Operator **regenerated** exposed n8n MCP **API key** (PAT); native OAuth `get_instance_context` / `search_workflows` **pass** |
| 2026-12-04 final | Non-destructive backup integrity check on `20261204T091926Z-1f2519a2` — manifest + SHA-256 **pass** (13 artifacts) |

## Confirmed damage (at incident)

- Loss of operational PostgreSQL business history and n8n-native DB state (workflows, credentials, executions) on the postgres volume.
- Loss of n8n persistent files volume and Ollama model cache (re-pullable).
- **Preserved:** EspoCRM operational MariaDB/file volumes (Nov 29), Git exports, `.env` / `N8N_ENCRYPTION_KEY`, `.release-backups/`.

## Restored assets (operational, verified R5/R6)

| Asset | Result |
|-------|--------|
| PostgreSQL + n8n files | From `20261203T130758Z-15fee7cc` + migrations **057–059** |
| Business counts | **105** invoices, **38** approvals, **57** outbox, pending **42**, digest **`f49fd8d…`**, floors **163/334**, gate **closed**, ledger **059** |
| Credentials | **4** decrypt proof (null device) |
| Workflows | **23/23** export parity; external Gmail/Telegram/SLA paths **inactive** per 7A invariants |
| Ollama | `qwen3:8b` manifest digest **verified** (benchmark SHA-256) |
| Dashboard | Auth smoke + privilege boundaries **pass** |
| MCP | Native `user-n8n` **72** tools / **3** resources (OAuth); `get_instance_context` / `search_workflows` **pass** |

## Unrecoverable gap

Any PostgreSQL/n8n changes **after backup 2026-12-03T13:08Z** and **before** the volume incident (**~20:42Z**) were never in a release bundle.

## Recovery verification (R5/R6)

| Suite | Result |
|-------|--------|
| `scripts/release-backup.py backup` + `verify` | **pass** on new bundle (see § New backup) |
| `scripts/verify-phase-7a.ps1` | **pass** |
| `tests/phase-7a-invariants.sql` | **pass** |
| `tests/test_docker_resource_guard.py` | **5/5** |
| `scripts/docker_resource_guard.py audit-scripts` | **pass** |
| Seven Compose services | **healthy** |

## Preventive safeguards (in repo)

| Control | Location |
|---------|----------|
| Ban `compose down -v` / prune patterns in scripts | `scripts/docker_resource_guard.py` |
| Integration project isolation | `nexus-ops-7b3e` allowlists |
| R2 rehearsal | `scripts/incident_r2_rehearsal.py` |
| R3 operational restore runner | `scripts/incident_r3_operational_restore.ps1` |
| Post-restore dashboard roles | `scripts/incident_r3_dashboard_roles.ps1` |

**Limitations:** Guards scan `scripts/` text; they do not intercept manual shell `docker` commands. Operational and integration projects still share the same default project name if both compose files are passed without an explicit isolated `--project-name`.

## New verified backup

| Field | Value |
|-------|--------|
| **ID** | `20261204T091926Z-1f2519a2` |
| **Created** | 2026-12-04T09:19:26Z |
| **Size** | **39,038,206** bytes, **13** artifacts |
| **Git revision** | `7ea7b2066a94c56a210e1645a4e8b3e5540b864c` |
| **Storage** | `.release-backups/` (restrictive ACL on Windows) |
| **Verify** | Disposable restore: migrations **59**, pending **42**, **4** credential decrypt, CRM + dashboard smoke on isolated resources |

Prior bundle **`20261203T130758Z-15fee7cc`** is **retained** (recovery source).

### Backup integrity (latest bundle, non-destructive)

On **2026-12-04** (post-incident closure), `checked_backup('20261204T091926Z-1f2519a2')` confirmed **`manifest.json`** presence, required artifact set, per-file sizes, and **SHA-256** hashes — **no** disposable restore run in this step.

### Preserve offline (encrypted, outside Git)

Copy to **authorized encrypted offline media** (separate from the workstation disk):

| Item | Location on host | Notes |
|------|------------------|--------|
| **Full release bundle** | `d:\NEXUS OPS\.release-backups\20261204T091926Z-1f2519a2\` | Entire directory including **`manifest.json`** |
| **Prior recovery bundle** (optional second copy) | `d:\NEXUS OPS\.release-backups\20261203T130758Z-15fee7cc\` | Pre-incident cut (~13:08Z) |
| **`N8N_ENCRYPTION_KEY`** | **Independent escrow** — same value as in live **`.env`** and bundle artifact **`environment`** | **Required** to decrypt n8n credentials after any postgres/n8n restore; **never** commit. Store separately from the tarball tree so loss of one copy does not lose both. |

**Bundle directory `20261204T091926Z-1f2519a2` — exact files (manifest lists **13** checksum’d payloads plus `manifest.json`):**

- `manifest.json`
- `postgres.dump`
- `postgres-roles.sql`
- `espocrm.sql.gz`
- `espocrm-files.tar.gz`
- `n8n-files.tar.gz`
- `environment` (contains compose secrets including `N8N_ENCRYPTION_KEY` — treat as **confidential**)
- `deployment.tar`
- `operator-password.txt`
- `action-operator-password.txt`
- `dashboard/database-password`
- `dashboard/operator-verifier`
- `dashboard/action-database-password`
- `dashboard/action-verifier`

Do **not** archive `.integration-7b3e.local.env` or chat logs. Ollama model blobs are **not** in the bundle (re-pull per docs).

## MCP security (final — OAuth)

| Topic | Assessment |
|-------|------------|
| **Active auth** | **OAuth** (Cursor one-click / browser consent). Logs: `MCP OAuth tokens persisted`, then `connect_success` on `http://localhost:5679/mcp-server/http`. |
| `~/.cursor/mcp.json` | `url` = `http://localhost:5679/mcp-server/http`, **empty `headers`** (no bearer). **Do not** switch to `127.0.0.1` after OAuth — resource origin must stay **`localhost`**. |
| Interim API key path | **Removed:** `NEXUS_OPS_N8N_MCP_TOKEN` **deleted** from Windows **User** env; **no** `supergateway` / `command` in `mcp.json`. |
| Allowlist | `%USERPROFILE%\.cursor\permissions.json` — **read / validate** tools only; mutations require approval |
| Figma / ATLAS | **Unchanged** (plugin/project MCP entries not in global `mcp.json`) |

### Invalidate the exposed MCP **API key** (PAT) without breaking OAuth

OAuth and the instance-level **personal access token (API key)** are separate credentials. n8n exposes **no MCP tool** (and no safe unattended API) to rotate this PAT without returning a **new secret** to the caller — rotation is therefore **operator UI only**. Do **not** paste the new token into chat, Git, env vars, or Cursor unless deliberately returning to API-key mode.

**Supported method (n8n UI):**

1. Open n8n at `http://localhost:5679` (owner login).
2. **Settings → Instance-level MCP**.
3. Under **Connect a client** (or **API key** / **Access token** for MCP), choose **Rotate access token** (wording may be **Regenerate**). This **invalidates** the previously exposed PAT immediately.
4. **Close** the new-token reveal without copying if OAuth is the only client in use (Cursor uses OAuth, not the PAT).
5. **Do not** revoke or remove the **Cursor** row under **Connected clients** — that is the OAuth client, not the PAT.
6. Post-check in Cursor (unchanged config): **Settings → MCP → n8n** still **Connected**, **72** tools / **3** resources; agent `get_instance_context` and `search_workflows` still succeed.

**Remediation status:** **Complete.** Interim `NEXUS_OPS_N8N_MCP_TOKEN` **absent**; `~/.cursor/mcp.json` unchanged (**localhost**, OAuth). Operator **regenerated** instance-level MCP **PAT** in n8n UI (old PAT invalidated). Post-rotation native **`get_instance_context`** and **`search_workflows`** **pass**. Cursor **OAuth client not revoked**.

## Remaining manual dependencies

- **Offline escrow:** encrypted copy of bundle **`20261204T091926Z-1f2519a2`** plus **independent** **`N8N_ENCRYPTION_KEY`** escrow (§ Preserve offline).
- **Phase 7B product work:** resume only after **explicit sign-off** (incident closure does not auto-unblock Phase 7B).

## Phase 7B readiness (post-incident)

| Gate | Status |
|------|--------|
| Operational restore + R5/R6 verification | **Closed / verified** |
| Latest protected backup (`20261204T091926Z-1f2519a2`) | **Intact** (manifest + checksums) |
| MCP security (OAuth + PAT rotation) | **Complete** |
| Docker/script guards in repo | **In place** |
| **Resume Phase 7B development** | **Not automatic** — requires explicit product sign-off; operational platform is **ready** to host resumed work |

## Lessons learned

1. Never use `down -v` on shared project names; integration teardown must use **`nexus-ops-7b3e`** only with allowlisted `rm -fv` services.
2. Release backups are the authoritative recovery point for postgres/n8n; Ollama remains a documented re-pull cache.
3. MCP: prefer **OAuth** on `localhost`; interim API-key + `supergateway` was retired after OAuth succeeded. Keep MCP URL host stable (`localhost` vs `127.0.0.1`) after OAuth binding.
4. After `pg_restore`, dashboard DB roles need **LOGIN** reconciled from `.dashboard-local/runtime/`.

## Related documents

- `docs/incident-7b-3e-1-recovery-assessment.md`
- `docs/incident-7b-3e-1-recovery-rehearsal.md`
- `docs/incident-7b-3e-1-operational-recovery.md`
- `docs/phase-7a-backup-and-restore.md`