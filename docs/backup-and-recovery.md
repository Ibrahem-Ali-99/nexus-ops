# Backup and recovery

Authoritative operational guidance for NEXUS OPS backups and recovery. Use this document for product operations. Historical engineering incident reports remain in the private engineering archive and are not required to operate a clean release.

## Create and verify a backup

1. Close the live gate, keep scheduled external workflows inactive, and confirm that no relevant leases are in flight.
2. From the repository root, run:

```powershell
py -3 scripts/release-backup.py backup
```

3. Record the backup ID. Store an independent protected copy of `N8N_ENCRYPTION_KEY` with recovery materials. Do not commit backup bundles or encryption keys to Git.
4. Validate with a disposable restore rehearsal that does **not** replace running volumes:

```powershell
py -3 scripts/release-backup.py verify --backup-id <id>
# or
py -3 scripts/release-backup.py drill
```

## What a release backup contains

| Artifact | Purpose |
| --- | --- |
| `postgres.dump` | PostgreSQL data, business history, workflow definitions, encrypted n8n credentials |
| `postgres-roles.sql` | Role definitions (passwords come from authorized current configuration during recovery) |
| EspoCRM SQL/files archives | CRM database and application volumes when included |
| `n8n-files.tar.gz` | Persistent n8n application files |
| environment / dashboard runtime archives | Private Compose and dashboard settings (never publish) |
| `manifest.json` | Checksums and sizes |

Ollama model layers are a rehydratable cache outside the backup. Keep the documented image and model digests for re-pull.

## Safe restore principles

- Prefer disposable verification before any operational cutover.
- Preserve the current authorized `N8N_ENCRYPTION_KEY`; do not blindly overwrite it from an older backup environment file.
- Reconcile PostgreSQL role passwords from current `.env` / dashboard local configuration after restore.
- Do not run `docker compose down -v` on project `nexus-ops`.
- Do not restore EspoCRM SQL over a newer live CRM volume without an explicit merge plan.
- After restore: apply migrations through **059**, verify workflow parity (**23/23**), and confirm invariants (live gate closed; floors and historical digest as documented for the recovered dataset).

## Operational volume-loss recovery (high level)

If operational PostgreSQL/n8n volumes were destroyed:

1. Stop n8n and dashboard (not `down -v`).
2. Restore PostgreSQL dump into the operational database volume.
3. Extract n8n files into `nexus-ops-n8n-data`.
4. Reconcile role passwords from current secrets.
5. Start services; apply migrations through 059.
6. Sync workflows from repository exports; run parity verification.
7. Confirm health, invariants and dashboard access.

Detailed host-specific recovery evidence remains in the private engineering archive. The clean product release is designed so disposable backup verification plus the steps above are sufficient for trained operators.

## Related

- [Troubleshooting](troubleshooting-guide.md)
- [Security checklist](security-deployment-checklist.md)
- [Configuration reference](configuration-reference.md)
