# NEXUS OPS troubleshooting and disaster recovery

**Rule:** Prefer diagnosis and reversible steps. **Never** destroy operational named volumes on project `nexus-ops`.

Authoritative product recovery guidance:

- [Backup and recovery](backup-and-recovery.md)

Private engineering incident evidence remains in the engineering archive and is not required for routine operations.

## Explicit prohibitions

| Action | Status |
| --- | --- |
| `docker compose down -v` on project `nexus-ops` | **Forbidden** |
| `docker volume prune` / deleting `nexus-ops-postgres-data`, `nexus-ops-n8n-data`, `nexus-ops-ollama-models` | **Forbidden** |
| Shared-file Compose teardown that includes operational + integration volumes | **Forbidden** |
| Blind restore of EspoCRM SQL over newer live CRM | **Forbidden** without merge plan |
| Committing `.env`, dumps, or decrypted credentials | **Forbidden** |

Integration disposable cleanup: project **`nexus-ops-7b3e`**, allowlisted `espocrm-7b3e*` only (`scripts/docker_resource_guard.py`).

## Docker Desktop unavailable

1. Confirm Docker Desktop / Engine is running (`docker info`).
2. Do not recreate volumes “to fix” Docker.
3. After Docker returns, `docker compose ps` and healthchecks; re-check invariants if the outage was long.

## Service health failures

```powershell
docker compose ps
docker compose logs --tail=100 <service>
```

| Symptom | Safe checks |
| --- | --- |
| postgres unhealthy | `pg_isready` via compose exec; disk space; do not delete volume |
| n8n unhealthy | Depends on postgres healthy; check encryption key present; logs |
| ollama unhealthy | GPU runtime; model volume present; `ollama list` via compose exec |
| espocrm unhealthy | MariaDB healthy first; site URL loopback |
| dashboard 503 | Reporting DB role / migrations; see 6A docs |

Restart a **single** service with `docker compose up -d <service>` when appropriate. Avoid project-wide `down -v`.

## Database authentication mismatch

After restore or password rotation, role passwords must match current `.env` / `.dashboard-local/`, not necessarily an old backup environment file ([backup and recovery](backup-and-recovery.md)).

1. Confirm `.env` values for `POSTGRES_*`, `NEXUS_OPS_DB_*`.
2. `ALTER ROLE` inside the running postgres container when reconciling.
3. Preserve `N8N_ENCRYPTION_KEY` from current authorized config.

## Dashboard authentication

- Wrong password: use `.dashboard-local/operator-password.txt` or rotate via `init-dashboard.ps1 -Rotate` (stops only dashboard).
- CSRF / origin failures: use loopback URL matching Compose port; no cross-origin clients.
- Session lost after restart: expected (in-memory sessions).

## Ollama model availability

```powershell
.\scripts\verify-ollama.ps1
# Re-pull if volume empty (large download — not run in Phase 7C packaging):
# .\scripts\init-ollama.ps1
```

Confirm digest matches `sha256:500a1f067a9f…b8b41` for `qwen3:8b` when verifying a recovered stack.

## MCP connectivity

- Unauthenticated `POST /mcp-server/http` → 401 is expected.
- Prefer OAuth-based MCP clients against `http://localhost:5679/mcp-server/http`; do not store personal access tokens in Git or tracked configuration.
- After credential exposure, rotate tokens in the n8n UI and prefer OAuth over long-lived PATs in local tooling.

## Workflow parity drift

```powershell
py -3 scripts/verify-workflow-parity.py
```

Drift means installed graphs differ from exports. Re-sync from `workflows/` using approved apply/sync scripts; do not hand-edit production JSON without export update. Target **23/23**.

## Migration failures

- Ledger should reach **059**.
- Do not skip trust-boundary migration 059 on recovered stacks that need invoice safety.
- Use `scripts/apply-nexus-ops-migrations.ps1`; for reproducibility testing prefer disposable DBs (`verify-migration-reproducibility.ps1`), not operational drops.

## Queue and lease recovery

- CRM sync leases: remediated reclaim paths from Phase 7B.3A; disposable matrix 11/11.
- Use dashboard authorized recovery actions / SQL fixtures designed for the case.
- EspoCRM **HTTP uncertain-write** recovery is **not** proven — escalate; do not invent writes.

## Backup verification

```powershell
py -3 scripts/release-backup.py verify --backup-id <id>
# or drill (creates backup + disposable verify; does not replace running volumes):
py -3 scripts/release-backup.py drill
```

See [backup and recovery](backup-and-recovery.md). Keep an independent escrow of `N8N_ENCRYPTION_KEY`.

## Disposable restore rehearsal

Verification uses uniquely named disposable resources. It is the safe rehearsal path. It is **not** an operational cutover.

## Controlled operational recovery

If operational postgres/n8n volumes were destroyed, follow [backup and recovery](backup-and-recovery.md):

1. Run Docker resource guard audits where available
2. Checksum-verify the backup
3. Stop n8n/dashboard (not `down -v`)
4. Restore dump + n8n files into operational volumes
5. Reconcile role passwords from **current** secrets
6. Bring services up; apply migrations through **059**
7. Sync workflows; verify parity and invariants
8. Do not blindly restore EspoCRM over newer CRM data

## Limits of automated Docker guards

`scripts/docker_resource_guard.py` blocks known unsafe argv patterns in scripts and can audit the tree. It does **not**:

- Prevent a human from typing `down -v` in a raw shell
- Replace offline encrypted backup custody
- Guarantee cross-host failover

Operators must keep independent encrypted backups and treat guards as a safety net, not a complete control.

## Credential hygiene

Never paste real passwords, API tokens, or `N8N_ENCRYPTION_KEY` into tickets, chat, or documentation. Rotate through approved scripts/UI only.
