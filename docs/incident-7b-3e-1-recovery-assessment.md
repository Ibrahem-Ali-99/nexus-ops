# Incident assessment — Phase 7B.3E.1 operational volume loss

**Status:** Assessment only — **no restoration performed.**  
**Phase work suspended:** 7B.3E.1 and all subsequent development.  
**Assessment UTC:** 2026-12-03 (~20:47Z observation window)

## 1. Containment (observed)

| Control | Observation |
|--------|-------------|
| Integration / benchmark runners | No closure runner active; last run **failed** at 20:41Z (`run-phase-7b-3e-1-integration-closure.ps1`, task 766762). |
| Destructive Docker commands this session | **None executed** during this assessment. |
| Operational EspoCRM | **Still running** (healthy ~7h uptime); MariaDB volumes created **2026-11-29** (not recreated 20:42Z). |
| PostgreSQL / n8n / Ollama | Containers **recreated ~20:42Z** on **new empty volumes**. |
| External workflows | n8n `workflow_entity` count **0** — nothing published in native DB (loss of definitions, not “active leakage”). |
| Live gate (`live_enabled`) | **`false`** in `nexus_ops.phase5d_orchestration_policy` — gate **closed**. |
| Orchestration floors | **`email_floor=0`, `crm_floor=0`** — **not** historical **163 / 334** (fresh policy row after empty DB + migrations). **Do not open live gate** until floors and digest verified after recovery. |
| Dashboard | Container **unhealthy** (health check **HTTP 503** — consistent with empty / uninitialized PostgreSQL business state). |
| Repository / ATLAS | Unchanged; ATLAS containers not modified. |

**Operator note:** Do not run `run-phase-7b-3e-1-integration-closure.ps1`, `run-phase-7b-3e-integration.ps1`, or `apply-nexus-ops-migrations.ps1` on the operational stack until a reviewed recovery plan is approved.

## 2. Incident scope — confirmed damage

### Root cause

**Command:** `docker compose … down -v`  
**Path:** Initial `scripts/run-phase-7b-3e-1-integration-closure.ps1` (pre-fix), invoked from the Phase 7B.3E.1 agent session.

**Mechanism:** Compose project name **`nexus-ops`** is shared between `compose.yaml` and `compose.integration-7b3e.yaml`. Teardown used **both files** with **`down -v`**, which removed **all** named project volumes, not only `espocrm-7b3e*` disposables.

**Evidence chain:**

- Agent transcript: closure script originally ended isolated CRM section with `docker compose @compose @envFiles --profile integration-7b3e down -v`.
- `docs/phase-7b-3e-1-integration-closure.md` documents the incident.
- `b25f8e9:scripts/run-phase-7b-3e-integration.ps1` still contained `down -v` for the integration profile (same project-name hazard until fixed).

**Post-incident recreation (not recovery):**

| Resource | Volume / signal | Created (UTC) | Current state |
|----------|-----------------|---------------|----------------|
| PostgreSQL data | `nexus-ops-postgres-data` | **2026-12-03T20:42:53Z** | Schema through migration **059** applied **20:43:49Z**; **no business history** |
| n8n | `nexus-ops-n8n-data` | **2026-12-03T20:42:53Z** | **0** workflows, **0** credentials, **0** executions in Postgres |
| Ollama cache | `nexus-ops-ollama-models` | **2026-12-03T20:42:53Z** | **`ollama list` empty** (no resident model) |

### PostgreSQL (read-only snapshot, operational DB)

| Check | Expected (7A) | Observed |
|-------|---------------|----------|
| `schema_migrations` max | ≤059 after forward migrate | **059** (empty-data migrate) |
| Historical CRM pending (id ≤64) | **42** | **0** |
| Digest | `f49fd8d30c701933364f1216e0725afe` | **(empty)** |
| `live_enabled` | false | **false** |
| `email_floor` / `crm_floor` | **163** / **334** | **0** / **0** |
| `workflow_entity` | many | **0** |
| `credentials_entity` | 4+ (per drill) | **0** |
| `execution_entity` | historical | **0** |
| `notification_outbox` | historical | **0** |
| `invoices` | historical | **0** |
| Monitor evidence 1776/1777 abandoned | 2 | **0** |
| Unlinked monitor traces | present | **0** |

### Preserved (not wiped)

| Asset | Evidence |
|-------|----------|
| **Operational EspoCRM file + DB volumes** | `nexus-ops-espocrm-*` created **2026-11-29**; `app-check` OK; sample **15** `account` rows in MariaDB |
| **Git repository** | Commits through `aff0185`; workflow **exports** under `workflows/` |
| **Native pre-sync backup** | `workflows/backups/phase-7b-3e-1/invoice-processing-native-pre-sync.json` |
| **Protected `.env`** | Present; includes **`N8N_ENCRYPTION_KEY`** (name confirmed; value not recorded) |
| **`.release-backups/`** | Four release bundles + rotation rollback artifacts (see §3) |
| **Disposable 7B.3E volumes** | `nexus-ops-espocrm-7b3e-*` (integration only) |
| **Historical eval artifacts** | `eval/results/*` from prior phases (unchanged) |

### Likely permanent loss (unless recovered from backup)

- All PostgreSQL business history, queues, floors, notification outbox, invoice rows, and **n8n-native workflow/credential/execution** data that existed **only** in the pre-20:42Z postgres volume.
- Any postgres writes **after** the latest release backup (**13:08Z**) and **before** the incident (**~20:42Z**) that were never captured in a newer bundle.
- Ollama model blobs in the old `nexus-ops-ollama-models` volume (re-pullable; not in release backup per phase-7a doc).

**Cross-system risk:** Operational EspoCRM MariaDB may be **ahead** of the EspoCRM SQL in the 13:08Z backup. Blind full-stack restore could **regress live CRM** if EspoCRM archives are applied over the intact Nov-29 volumes without a deliberate merge strategy.

## 3. Recovery inventory (verified read-only)

### Release backups (`.release-backups/`)

| Backup ID | Created (UTC) | `postgres.dump` bytes | SHA-256 (matches manifest) | `source_revision` (short) |
|-----------|---------------|-------------------------|----------------------------|---------------------------|
| `20261203T114348Z-8849d164` | 11:43 | ~8.18 MB | (per manifest) | (older) |
| `20261203T115921Z-39837bd5` | 11:59 | ~8.20 MB | (per manifest) | (older) |
| `20261203T124551Z-b28536f1` | 12:45 | ~8.20 MB | (per manifest) | `c0556b79` — **7A drill** (doc: migration **056**, digest **42**) |
| **`20261203T130758Z-15fee7cc`** | **13:08** | **8,202,856** | **`e31e8012…`** ✓ | **`62cfd70`** — latest pre-incident bundle |

**Latest bundle artifact coverage:**

- `postgres.dump`, `postgres-roles.sql`
- `espocrm.sql.gz`, `espocrm-files.tar.gz`
- `n8n-files.tar.gz`
- `environment` (1305 bytes), `dashboard/`, deployment tar, manifest

**Dump migration ledger (extracted via disposable `pg_restore`, no operational write):** highest applied migration **`056_nexus_ops_phase_7a_retire_unscoped_claims.sql`** — backups **do not** include **057 / 058 / 059** data.

**Integrity:** `20261203T130758Z-15fee7cc/postgres.dump` on-disk SHA-256 matches `manifest.json` (verified this assessment).

### Credential / rotation sidecars (not full backups)

| File | Role |
|------|------|
| `phase-7a-3-pre-rotation.env` | Pre-rotation compose snapshot |
| `phase-7a-3-pre-espocrm-admin.env` | Pre–EspoCRM admin rotation |
| `phase-7a-3-nexus-ops-app.rollback` | DB app role rollback pointer |
| `phase-7a-3-espocrm-admin.rollback` / `.next` | EspoCRM admin rotation flow |

### Workflow exports (implementation parity, not native DB)

Repository exports under `workflows/*.export.json` plus `workflows/backups/**` — authoritative for **post-restore native sync**, including invoice trust boundary (`mQY0O3HhkFk2mtfG`).

### Ollama

No model archive in release backup; document image / model digest from compose and re-pull **`qwen3:8b`** after volume restore or fresh cache.

## 4. Recovery compatibility

| Topic | Assessment |
|-------|------------|
| **Implementation vs data** | Git at `aff0185` includes 7B.3A–7B.3E.1 harness + migrations **057–059**. Restore data from **056** dump, then **forward-apply** `057`, `058`, `059` from repo (do not skip or replay on fabricated data). |
| **`N8N_ENCRYPTION_KEY`** | **Must remain the current in-place key** when reloading `credentials_entity` from dump; replacing `.env` from `environment` artifact may rotate unrelated secrets — **compare hashes, merge field-by-field** under review. |
| **`.env` vs backup `environment`** | SHA-256 **differs** (backup `d500910b…` 1305 B vs current `.env` `ba5d787f…` 1321 B) — post-backup local changes (likely rotations). **Do not blind-copy** backup environment over current protected config. |
| **DB role passwords** | `postgres-roles.sql` from backup + passwords from **current** authorized `.env` / `.dashboard-local/` per phase-7a doc. |
| **EspoCRM** | Live volumes likely **newer** than `espocrm.sql.gz` in 13:08Z backup — prefer **postgres + n8n restore first**; treat EspoCRM archive restore as **optional / merge** with explicit diff, not default. |
| **Invoice native drift** | After n8n DB restore, run `scripts/sync_n8n_workflow_nodes.py` on invoice export if post-7B.3C.1 node graph required (export in git is authoritative). |

## 5. Recovery verification targets (post-restore, no cheating)

Use `tests/phase-7a-invariants.sql`, `scripts/verify-workflow-parity.py`, `scripts/release-backup.py verify` / drill patterns, and service health checks:

1. Historical pending **42** + digest **`f49fd8d30c701933364f1216e0725afe`**
2. Floors **163 / 334** with **`live_enabled = false`**
3. n8n **credential decrypt** smoke (4 credentials in drill reference)
4. Native workflow count + **parity** vs exports; external IDs still inactive
5. Migration ledger **059** with **restored** row content, not empty tables
6. Notification outbox / lease invariants
7. Ollama model resident + documented digest
8. Seven operational services healthy (dashboard readiness off 503)
9. EspoCRM `app-check` and CRM counts consistent with chosen CRM restore strategy

**Forbidden:** Editing floors, digest, or row counts to satisfy tests without restoring source data.

## 6. Destructive-command safeguards (proposal — not implemented)

**Remaining hazard patterns in repo:**

| Location | Pattern | Risk |
|----------|---------|------|
| `scripts/run-phase-7b-3e-*` | `docker compose … rm -fv espocrm-7b3e*` | Low if **isolated compose file only** (current uncommitted fix) |
| `docs/phase-7b-3e-integration-performance.md` | documents `down -v` | Documentation encouraging unsafe teardown |
| `README.md` | `docker compose down` (no `-v`) | Operational stop only |
| Historical `b25f8e9` integration script | `down -v` | **High** if run from old checkout |

**Recommended permanent controls:**

1. **`COMPOSE_PROJECT_NAME=nexus-ops-7b3e`** (or separate project) for **all** integration compose — never merge integration overlay with operational `compose.yaml` for teardown.
2. **Ban `down -v` / `volume prune`** in `scripts/` via CI grep gate; integration cleanup **allowlist**: service names matching `^espocrm-7b3e` only.
3. **Explicit env guard:** `NEXUS_OPS_ALLOW_VOLUME_DESTROY=1` required for any `rm -fv` on volumes.
4. **Restore path separation:** only `scripts/release-backup.py` may replace `nexus-ops-postgres-data` / `nexus-ops-n8n-data` (with interactive confirmation).
5. Update integration docs to **remove** `down -v` examples on shared project name.

## 7. Recommended recovery sequence (for review — do not run yet)

1. **Freeze:** Confirm live gate closed; keep Gmail/Telegram/scheduled workflows inactive; snapshot current empty volumes for forensics (optional tarball of volume IDs/metadata only).
2. **Verify backup:** `python scripts/release-backup.py verify --backup-id 20261203T130758Z-15fee7cc` (disposable network; does not touch operational volumes per design — **confirm script behavior before run**).
3. **Plan EspoCRM:** Decide **postgres+n8n-only restore** vs full bundle including `espocrm.sql.gz` (default **skip EspoCRM archive** if MariaDB counts/app-check justify keeping live volumes).
4. **Stop operational consumers** (n8n, dashboard) without `-v`; restore PostgreSQL from `postgres.dump` + roles per phase-7a doc using **current** role passwords.
5. **Restore `n8n-files.tar.gz`** into `nexus-ops-n8n-data` with permissions; **retain current `N8N_ENCRYPTION_KEY`**.
6. **Forward migrations:** Apply **057, 058, 059** only if not present after restore (dump stops at **056**).
7. **Re-import / sync workflows** if dump workflow graph predates exports; `verify-workflow-parity.py`; invoice sync script.
8. **Ollama:** pull `qwen3:8b`; confirm `OLLAMA_NUM_PARALLEL=1`, `OLLAMA_KEEP_ALIVE=10m`.
9. **Regression:** 7A invariants, lease matrix, trust tests, workflow parity, seven-service health.
10. **Post-incident:** New release backup after verified steady state; implement §6 safeguards before resuming 7B.3E.1.

### Recovery risks

| Risk | Mitigation |
|------|------------|
| Wrong encryption key → undecryptable credentials | Never overwrite `N8N_ENCRYPTION_KEY` without key escrow check |
| EspoCRM regression | Avoid restoring EspoCRM SQL over intact volumes without diff |
| Lost data 13:08–20:42Z | Accept gap or locate another backup; do not fabricate |
| Migrations 057–059 on empty DB | Restore **056 dump first**, then forward migrate |
| Dashboard 503 | Expected until postgres business state restored |

### Manual dependencies

- Reviewer approval of this plan before any restore command.
- PowerShell 7 + local Python path used by `release-backup.py`.
- Windows Docker address pool exhaustion (observed during failed 7B.3E.1 run) may affect **verify** subnet — use documented reserved subnet from backup tool.

---

## Evidence files (sanitized)

| Path | Purpose |
|------|---------|
| `eval/results/raw/backup-schema_migrations_data.sql` | Max migration **056** in latest bundle (extracted disposable) |
| Volume inspect timestamps | postgres/n8n/ollama **2026-12-03T20:42:53Z** |
| Agent transcript `0dd1173f-4913-42f1-b7e7-03dccc73ff9f` | `down -v` introduction and fix |

**No restoration performed. No secrets recorded in this document.**