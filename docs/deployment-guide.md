# NEXUS OPS deployment guide

**Scope:** Documented self-hosted deployment for a controlled localhost operating posture.  
**Companion:** [Configuration reference](configuration-reference.md) · [Security checklist](security-deployment-checklist.md) · [Troubleshooting](troubleshooting-guide.md)

## Verification status (read this first)

| Procedure | Status |
| --- | --- |
| Documented Compose layout, env template, migrations through **059**, workflow exports, model digest | Derived from repository + prior verified sessions |
| Operational recovery procedures documented | Yes — see [backup and recovery](backup-and-recovery.md) |
| **Isolated greenfield install** (`nexus-ops-9b-greenfield`) | **Yes** — Phase 9B; see [phase-9b-installation-qualification.md](phase-9b-installation-qualification.md) |
| **Independent clean-host / blank Linux installation** | **No** — still outstanding |
| Cross-system cutover / production failover tested | **No** |

Greenfield bootstrap uses `compose.greenfield-9b.yaml`, `.env.9b-greenfield`, `scripts/bootstrap_n8n_workflows.py`, and `tests/phase-9b-greenfield-invariants.sql` (floors 0/0). Do **not** apply recovered-host floors 163/334 to empty installs.

## 1. Supported host environment

**Verified reference host (historical):** Windows 10/11 with Docker Desktop, PowerShell 7, NVIDIA GPU (documented RTX 5070 / 12 GiB class), sufficient RAM for n8n + Ollama + EspoCRM + dashboard (~16+ GiB recommended in practice; early README cited 4 GiB for n8n-only foundation).

**Software**

- Docker Desktop or Docker Engine with Compose v2
- PowerShell 7 on Windows (or Bash + OpenSSL on Linux/macOS for secret init)
- Python 3 for backup/parity helpers (use a real interpreter, not the Microsoft Store stub)
- NVIDIA Container Toolkit / Docker Desktop GPU support for Ollama

**Out of scope for this guide:** public internet exposure, Kubernetes, managed cloud PaaS, ATLAS.

## 2. Repository layout (operator-relevant)

```text
compose.yaml                 # Operational project name: nexus-ops
compose.integration-7b3e.yaml # Disposable integration only (project nexus-ops-7b3e)
.env.example                 # Template — never commit real .env
database/migrations/         # Through 059_nexus_ops_phase_7b_3c_1_invoice_trust_boundary.sql
workflows/*.export.json      # Versioned workflow graphs
scripts/                     # Secrets, migrations, parity, backup, guards
dashboard/                   # Operator UI
docs/                        # This documentation tree
release/phase-7c-release-manifest.json
```

## 3. Prerequisites check (static / local)

```powershell
docker --version
docker compose version
docker info
```

Confirm GPU visibility for Ollama before relying on local inference. Do not run destructive volume commands during checks.

## 4. Environment configuration

1. Copy secrets from the template **once**:

```powershell
.\scripts\init-secrets.ps1
```

(POSIX: `./scripts/init-secrets.sh`)

2. Review `.env` against [.env.example](../.env.example). Required families: PostgreSQL admin + n8n DB role, `N8N_ENCRYPTION_KEY`, `NEXUS_OPS_DB_*`, optional CRM and dashboard ports.
3. **Never commit** `.env`, `.dashboard-local/`, or `.release-backups/`.
4. Keep `N8N_ENCRYPTION_KEY` stable for the life of encrypted n8n credentials; store an independent protected copy with backups ([backup and recovery](backup-and-recovery.md)).

For EspoCRM profile secrets, use `scripts/init-espocrm-secrets.ps1` / `.sh` when enabling `--profile crm`.

## 5. Start core services

Documented order (not executed in Phase 7C):

```powershell
docker compose config --quiet
docker compose pull
docker compose up -d postgres n8n ollama
docker compose --profile crm up -d
docker compose --profile dashboard up -d --build dashboard
docker compose ps
```

Host bindings (defaults):

| Service | Host |
| --- | --- |
| n8n | `127.0.0.1:5679` |
| EspoCRM | `127.0.0.1:5680` |
| Dashboard | `127.0.0.1:5690` |
| PostgreSQL / MariaDB / Ollama | **no host ports** |

## 6. PostgreSQL initialization and migrations

- First empty `nexus-ops-postgres-data` volume runs `database/init-data.sh` (n8n non-root role).
- Apply NEXUS OPS migrations:

```powershell
.\scripts\apply-nexus-ops-migrations.ps1
```

Expected ledger maximum for the frozen product: **059** (`059_nexus_ops_phase_7b_3c_1_invoice_trust_boundary.sql`).

Changing DB passwords after volume creation requires intentional `ALTER ROLE`, not re-running init scripts.

## 7. Ollama model setup

```powershell
.\scripts\init-ollama.ps1
# or verify: .\scripts\verify-ollama.ps1
```

Frozen model: `qwen3:8b`  
Digest: `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`  
Compose inference settings: `OLLAMA_NUM_PARALLEL=1`, `OLLAMA_CONTEXT_LENGTH=4096`, `OLLAMA_KEEP_ALIVE=10m`, cloud disabled.

Model blobs live in `nexus-ops-ollama-models` and are **outside** release-backup content; re-pull after volume loss using the documented digest.

## 8. n8n workflow installation

1. Complete n8n owner setup in the browser on first boot (`http://127.0.0.1:5679`).
2. Import / sync versioned exports under `workflows/` (operator or approved sync scripts such as those used in recovery).
3. Verify parity:

```powershell
py -3 scripts/verify-workflow-parity.py
```

Target: **23/23** parity for the tracked set.

4. Create n8n credentials in the UI only (Gmail, Telegram, EspoCRM API, PostgreSQL). Do not paste secrets into Git.

Accepted production prompt constants (frozen):

| Lane | Prompt / config |
| --- | --- |
| Email | `phase-7b-3b-boundaries-v1` + selective review |
| Invoice | `phase-4d-1-v2-split-header-lines` + 7B.3C.1 trust boundary |
| Sales | `phase-5a-sales-lead-v1` + 7B.3A safeguards |
| Support | Phase 5C.2 grounded extractor |

## 9. EspoCRM configuration

- Start with `--profile crm`.
- Complete admin setup; configure API user for n8n with least privilege.
- Site URL remains loopback (`http://localhost:5680` by default).
- No SMTP credentials are configured by Compose; mail is forced to external client semantics.
- Do not restore EspoCRM SQL over a newer live CRM volume without an explicit merge plan ([backup and recovery](backup-and-recovery.md)).

## 10. Dashboard initialization

With PostgreSQL healthy and migrations including reporting/workspace/actions (≥047–053; current stack through 059):

```powershell
.\scripts\init-dashboard.ps1
docker compose --profile dashboard up -d --build dashboard
```

Operator password is generated under `.dashboard-local/` (Git-ignored). Open `http://127.0.0.1:5690`. Details: [Operator manual](operator-manual.md).

## 11. Credential setup checklist

| Secret | Storage | Notes |
| --- | --- | --- |
| Compose `.env` | Host, Git-ignored | Includes DB roles and `N8N_ENCRYPTION_KEY` |
| n8n provider credentials | Encrypted in PostgreSQL via n8n | UI-managed |
| Dashboard operator password | `.dashboard-local/` | Outside container secret mount |
| EspoCRM admin | Compose env + CRM UI | Rotate via supported CRM procedures |

## 12. Service health verification

```powershell
docker compose ps
# Optional regression entry (may create disposable DBs — read script flags first):
# pwsh -File scripts/verify-phase-7a.ps1
py -3 scripts/verify-workflow-parity.py
# Read-only invariants when operational DB is available:
# run tests/phase-7a-invariants.sql via approved psql path
```

Expect seven healthy services on the reference stack: `postgres`, `n8n`, `ollama`, `espocrm-db`, `espocrm`, `espocrm-daemon`, `dashboard`.

## 13. Correct workflow publication states (controlled demonstration)

**Keep inactive / unpublished for demonstration posture** (IDs from parity helper):

- `8Slynt5QWZyRplji` — Gmail ingestion
- `ewD5oN27OCwcmPAv`, `Pk4eQueT4LwS4ce7` — Telegram paths
- `NxOpsPh5D1CrmJob` — CRM background job
- `NxOpsPh5C2SlaMon` — SLA monitor
- `NxOpsPh6C1Rec`, `NxOpsPh6C1Cb` — recovery/callback related
- `NxOpsPh6C2Mon` — internal monitoring
- `NxOpsPh7ADoc` — synthetic document demo (manual trigger only)

**Live gate:** closed (`live_enabled=false`). Historical floors and CRM digest must remain intact on recovered operational data (see invariants).

Manual triggers of inactive synthetic workflows are the approved demo path. Do **not** open the live gate or publish Gmail/Telegram for Phase 7C packaging.

## 14. Controlled demonstration mode

1. Live gate closed; external scheduled workflows inactive.
2. Loopback-only host binds.
3. Operators use the dashboard for review; n8n remains the automation engine.
4. No live mailbox retrieval, Telegram delivery, outbound customer email, or CRM mutation campaigns.
5. Prefer synthetic / historical filters in the workspace UI.

## 15. Stopping services safely

```powershell
docker compose stop
# or
docker compose down
```

**Prohibited on project `nexus-ops`:** `docker compose down -v`, `volume prune`, deleting named volumes `nexus-ops-postgres-data`, `nexus-ops-n8n-data`, `nexus-ops-ollama-models`, or operational EspoCRM volumes.

Disposable integration cleanup uses **project `nexus-ops-7b3e`** and allowlisted `espocrm-7b3e*` services only (`scripts/docker_resource_guard.py`).

## 16. Related procedures

- Backup and recovery: [backup-and-recovery.md](backup-and-recovery.md)
- Engineering acceptance: [engineering-handover.md](engineering-handover.md)
- Workflow imports in a clean release use sanitized exports under `workflows/` (see `workflows/README.md`).
