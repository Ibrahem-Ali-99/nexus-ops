# Incident R2 — backup validation and disposable restore rehearsal

**Authorization:** Disposable recovery only. **Operational restoration not performed.**  
**Primary bundle:** `20261203T130758Z-15fee7cc` (2026-12-03T13:08:00Z)  
**Evidence:** `eval/results/incident-r2-rehearsal.json`  
**Runner:** `python scripts/incident_r2_rehearsal.py 20261203T130758Z-15fee7cc`

## 1. Safeguards implemented (pre-rehearsal)

| Control | Implementation |
|---------|----------------|
| Ban `docker compose down -v` in `scripts/` | `scripts/docker_resource_guard.py` + `audit-scripts` CLI; unit tests |
| Distinct integration project | `compose.integration-7b3e.yaml` → **`name: nexus-ops-7b3e`** |
| Cleanup allowlist | Integration services `espocrm-7b3e*` only; volumes `nexus-ops-espocrm-7b3e-*` and `nexus-ops-dr-*` |
| Operational / ATLAS rejection | Negative tests refuse `nexus-ops-postgres-data`, `nexus-ops-postgres-1`, ATLAS prefixes |
| Integration runners | `--project-name nexus-ops-7b3e` on all integration compose invocations |

## 2. Backup validation

All four manifests under `.release-backups/` passed `checked_backup()` checksum verification.

**Primary bundle contents (PostgreSQL dump TOC, read-only):**

| Asset in `postgres.dump` | Present |
|--------------------------|---------|
| `public.workflow_entity` | ✓ |
| `public.credentials_entity` | ✓ |
| `public.execution_entity` | ✓ |
| `public.workflow_history` | ✓ |
| `nexus_ops.schema_migrations` | ✓ |
| Business tables (invoices, approvals, outbox, CRM queue) | ✓ |

**`release-backup.py verify` (disposable `nexus-ops-dr-*` only):** exit **0**, ~**21.9s** restore.

| Check | Result |
|-------|--------|
| Historical pending | **42** |
| Digest | **`f49fd8d30c701933364f1216e0725afe`** |
| Floors (closed gate) | **163 / 334**, `live_enabled=false` |
| Credentials decrypted (count only) | **4** |
| Migration max in dump | **056** |
| CRM tables / cases (disposable MariaDB) | **141 / 12** |
| n8n file archive hashes | **331** files matched |
| Dashboard outage/recovery probe | **1.23s** |

## 3. Disposable PostgreSQL restore (second pass)

Isolated container `nexus-ops-dr-*` only — **no operational volume writes.**

**Pre-migration counts from restored backup:**

| Metric | Count |
|--------|------:|
| Workflows (`workflow_entity`) | 78 |
| Credentials | 4 |
| Executions | 1997 |
| Workflow history rows | 78 |
| Invoices | 105 |
| Approval requests | 38 |
| Notification outbox | 57 |
| Migration ledger max | 56 |

Historical invariants on disposable DB: **pending 42**, digest match, floors **163/334**, gate **closed**.

## 4. Forward migrations 057–059 (disposable only)

Applied from repository SQL on the disposable database:

- `057_nexus_ops_phase_7b_3a_untrusted_text_and_lease_reclaim.sql`
- `058_nexus_ops_phase_7b_3a_claim_inquiry_reclaim_qualify.sql`
- `059_nexus_ops_phase_7b_3c_1_invoice_trust_boundary.sql`

**`tests/phase-7a-invariants.sql` on disposable DB after forward migrate:** **pass** (exit 0).

## 5. Credential compatibility

| Key source | Decrypted credential count (stdout only, no payload) |
|------------|------------------------------------------------------|
| Backup `environment` `N8N_ENCRYPTION_KEY` | **4** |
| Current `.env` `N8N_ENCRYPTION_KEY` | **4** |

**Conclusion:** Current operational encryption key is **compatible** with backed-up credential blobs. After operational restore, use **current** `.env` (including `N8N_ENCRYPTION_KEY`); reconcile **rotated** PostgreSQL role passwords from `postgres-roles.sql` + current `.env` / `.dashboard-local/` — do not blind-restore the backup `environment` file (hash differs from current `.env`).

## 6. Workflow recovery plan (not executed on operational n8n)

- Backup contains **78** native workflows; **30** tracked exports in `workflows/*.export.json` — all export IDs **present** in backup.
- **48** additional native IDs in backup are QA/harness/history workflows not mirrored as exports — **expected**.
- **Post-restore sync order (operational, when authorized):**
  1. Restore `postgres.dump` → native workflow + credential rows return.
  2. Forward-apply migrations **057–059** if not already in restored ledger.
  3. Run `scripts/sync_n8n_workflow_nodes.py` for exports changed after backup commit (`62cfd70`), especially **`mQY0O3HhkFk2mtfG`** (7B.3C.1 trust boundary).
  4. `python scripts/verify-workflow-parity.py` — parity before any activation.
  5. Reconcile **7B.3B** email classifier export vs native published version if adoption post-dates backup.

## 7. Ollama

Required artifact: **`qwen3:8b`** at  
`sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`

Operational `nexus-ops-ollama-models` is **empty** (post-incident). After operational restore:

```powershell
docker compose exec -T ollama ollama pull qwen3:8b@sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41
docker compose exec -T ollama ollama show qwen3:8b --verbose
```

Do not substitute a different digest.

## 8. Operational EspoCRM (preserved, read-only)

Operational MariaDB volumes **unchanged** since 2026-11-29. Sample **15** accounts observed during assessment. **Do not** restore `espocrm.sql.gz` from bundle over live volumes without explicit merge analysis — disposable verify used bundle CRM only inside `nexus-ops-dr-*`.

**Reconciliation:** After PostgreSQL restore, compare `nexus_ops.sales_crm_sync_queue` remote IDs to operational EspoCRM entities (read-only API/SQL).

## 9. Controlled operational recovery plan (for approval — not executed)

| Step | Action | Irreversible? |
|------|--------|----------------|
| 0 | Snapshot metadata of current empty volumes (optional forensic tar of volume IDs) | Low |
| 1 | Close live gate; confirm external workflows inactive | No |
| 2 | Stop **n8n**, **dashboard** (not `down -v`) | No |
| 3 | Restore `postgres.dump` + `postgres-roles.sql` into **`nexus-ops-postgres-data`** using release-backup procedure | **Yes** (overwrites current empty DB) |
| 4 | Restore `n8n-files.tar.gz` into **`nexus-ops-n8n-data`** | **Yes** |
| 5 | Keep **current** `.env`; reapply role passwords from roles SQL + dashboard files | No |
| 6 | Forward migrations **057–059** if ledger stops at **056** | Yes (schema change) |
| 7 | `sync_n8n_workflow_nodes.py` for post-backup exports | Yes (native graph) |
| 8 | Pull Ollama model at pinned digest | No |
| 9 | Start postgres → n8n → ollama → espocrm → dashboard | No |
| 10 | Verify: 7A invariants, workflow parity, 7 services, decrypt 4 credentials, no external activation | No |

**Rollback:** If restore fails before cutover, stop services; empty volumes may be replaced again from a **new** backup — **no automatic rollback** of overwritten volumes without a pre-restore copy.

**Blockers before operational restore:**

- Explicit operator authorization (this R2 step is **not** that authorization).
- Confirm gap **13:08–20:42 UTC** data loss is acceptable.
- EspoCRM merge strategy signed off.

## 10. Remaining blockers

| Blocker | Status |
|---------|--------|
| Operational volume restore | **Not started** |
| Post-backup business writes (13:08–incident) | **Unrecoverable** from bundle |
| Dashboard unhealthy on empty DB | Expected until restore |
| Phase 7B | **Suspended** |

---

**Reproduce R2 (disposable only):**

```powershell
$py = Join-Path $env:LOCALAPPDATA 'Python\bin\python.exe'
& $py scripts\docker_resource_guard.py audit-scripts
& $py -m unittest tests\test_docker_resource_guard.py
& $py scripts\incident_r2_rehearsal.py 20261203T130758Z-15fee7cc
```