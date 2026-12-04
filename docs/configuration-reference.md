# NEXUS OPS configuration reference

Exact values are taken from repository Compose/Dockerfiles/eval configs as of Phase 7C packaging. No secrets are embedded.

Machine-readable twin: `release/phase-7c-release-manifest.json`.

## Compose project and profiles

| Item | Value |
| --- | --- |
| Operational project name | `nexus-ops` (`compose.yaml`) |
| Integration disposable project | `nexus-ops-7b3e` (`compose.integration-7b3e.yaml`) |
| Profiles | `crm`, `dashboard` (and integration profile on the disposable file) |

## Service versions and images

| Service | Image / build | Source |
| --- | --- | --- |
| postgres | `postgres:18.7-alpine` | `compose.yaml` |
| n8n | build `Dockerfile.n8n` → `nexus-ops-n8n:2.49.8-ocr` from `docker.n8n.io/n8nio/n8n:2.49.8` | Dockerfile + compose |
| ollama | `ollama/ollama@sha256:a61a8fd395dbb931cc8cb1b5da7a2510746575c87113fdc45b647ee59ef7f808` | compose |
| dashboard | build `./dashboard` | compose profile `dashboard` |
| espocrm / daemon | build `Dockerfile.espocrm` → `nexus-ops-espocrm:10.0.11-phase7a` from `espocrm:10.0.11@sha256:f20fbaad7d54771c1b6062bd6946d5cb50f4eb4cce232b8c7c4e08789f860e41` | Dockerfile + compose |
| espocrm-db | `mariadb:11.8.10` | compose |

## Host and internal ports

| Service | Host bind | Container port |
| --- | --- | --- |
| n8n | `127.0.0.1:${N8N_HOST_PORT:-5679}` | 5678 |
| dashboard | `127.0.0.1:${DASHBOARD_HOST_PORT:-5690}` | 8000 |
| espocrm | `127.0.0.1:${ESPOCRM_HOST_PORT:-5680}` | 80 |
| postgres | none | 5432 (Compose network) |
| ollama | none | 11434 (Compose network) |
| espocrm-db | none | 3306 (CRM internal network) |

## Networks

| Network | Name | Purpose |
| --- | --- | --- |
| default | `nexus-ops_default` | postgres, n8n, ollama, dashboard |
| espocrm_frontend | `nexus-ops-espocrm-frontend` | n8n ↔ EspoCRM HTTP; dashboard probe |
| espocrm_internal | `nexus-ops-espocrm-internal` | MariaDB ↔ EspoCRM only (`internal: true`) |

## Persistent volumes (operational)

| Volume name | Use |
| --- | --- |
| `nexus-ops-postgres-data` | PostgreSQL / n8n DB + NEXUS OPS business data |
| `nexus-ops-n8n-data` | n8n home / encryption-backed files |
| `nexus-ops-ollama-models` | Local model blobs (not in release backup) |
| `nexus-ops-espocrm-db-data` | MariaDB |
| `nexus-ops-espocrm-data` | EspoCRM data |
| `nexus-ops-espocrm-custom` | EspoCRM custom |
| `nexus-ops-espocrm-custom-client` | EspoCRM client custom |

**Operational vs disposable:** Never delete the volumes above for “cleanup.” Disposable integration resources are named `espocrm-7b3e*` under project `nexus-ops-7b3e` only.

## Environment variables (names only)

From `.env.example` / compose interpolation:

- Ports / TZ: `N8N_HOST_PORT`, `DASHBOARD_HOST_PORT`, `ESPOCRM_HOST_PORT`, `GENERIC_TIMEZONE`, `TZ`
- PostgreSQL: `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`, `POSTGRES_NON_ROOT_USER`, `POSTGRES_NON_ROOT_PASSWORD`
- n8n: `N8N_ENCRYPTION_KEY`
- App role: `NEXUS_OPS_DB_ROLE`, `NEXUS_OPS_DB_PASSWORD`
- Ollama hints: `OLLAMA_MODEL`, `OLLAMA_CONTEXT_LENGTH`, `OLLAMA_NUM_PARALLEL`, `OLLAMA_MAX_LOADED_MODELS`
- EspoCRM: `ESPOCRM_DB_*`, `ESPOCRM_ADMIN_*`
- Integration-only placeholders: `INTEGRATION_7B3E_*` (disposable stack; never point at operational CRM volumes)

Dashboard runtime secrets are provisioned under `.dashboard-local/` by `scripts/init-dashboard.ps1`, not committed.

## Credential ownership

| Credential class | Owner | Store |
| --- | --- | --- |
| Compose secrets | Host operator | `.env` (ACL-protected) |
| n8n encryption key | Host operator | `.env` + independent escrow with backups |
| n8n provider creds (Gmail/Telegram/EspoCRM/Postgres) | n8n instance | Encrypted rows in PostgreSQL |
| Dashboard operator | Host operator | `.dashboard-local/` |
| EspoCRM admin | Host operator | Compose env + CRM |

## Model and inference

| Setting | Value |
| --- | --- |
| Model | `qwen3:8b` |
| Digest | `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41` |
| Quantization (eval record) | Q4_K_M |
| `temperature` / `think` / `num_ctx` | 0 / false / 4096 |
| `OLLAMA_NUM_PARALLEL` | 1 |
| `OLLAMA_MAX_LOADED_MODELS` | 1 |
| `OLLAMA_MAX_QUEUE` | 4 |
| `OLLAMA_KEEP_ALIVE` | 10m |
| `OLLAMA_NO_CLOUD` | 1 |
| Chat endpoint (in-compose) | `http://ollama:11434/api/chat` |

Source: `compose.yaml`, `eval/configs/suites.json`.

## Database migrations

Latest required product migration: **059**

`database/migrations/059_nexus_ops_phase_7b_3c_1_invoice_trust_boundary.sql`

Apply via `scripts/apply-nexus-ops-migrations.ps1` / `.sh`. Historical docs mentioning ledger **056** are pre-7B.3A/3C.1.

## Accepted production prompts / configs

| Lane | Accepted | Explicitly rejected |
| --- | --- | --- |
| Email | `phase-7b-3b-boundaries-v1` + selective review | evidence-only / hybrid policies not selected |
| Invoice extraction | `phase-4d-1-v2-split-header-lines` | `phase-7b-3c-boundaries-v1` |
| Invoice safety | 7B.3C.1 trust boundary + migration 059 | — |
| Sales | `phase-5a-sales-lead-v1` + 7B.3A | `phase-7b-3d-sales-evidence-v1` |
| Support | Phase 5C.2 grounded extractor | `phase-7b-3d-support-grounded-v1` |

## Workflow IDs that must remain inactive (demo posture)

From `scripts/verify-workflow-parity.py`:

`8Slynt5QWZyRplji`, `ewD5oN27OCwcmPAv`, `Pk4eQueT4LwS4ce7`, `NxOpsPh5D1CrmJob`, `NxOpsPh5C2SlaMon`, `NxOpsPh6C1Rec`, `NxOpsPh6C1Cb`, `NxOpsPh6C2Mon`, `NxOpsPh7ADoc`

Parity target: **23/23** against repository exports for the tracked active/inactive set.

## Invariants (recovered operational baseline)

| Gate | Value |
| --- | --- |
| Live gate | closed |
| Email floor | 163 |
| CRM floor | 334 |
| Historical pending CRM | 42 |
| Digest | `f49fd8d30c701933364f1216e0725afe` |

Source: Phase 7A invariants / 7B.3E–7B.3F verification artifacts.

## Related docs

- [Deployment guide](deployment-guide.md)
- [Technical evaluation](phase-7b-final-evaluation.md)
- [Backup and recovery](backup-and-recovery.md)
