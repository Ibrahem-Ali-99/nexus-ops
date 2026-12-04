# NEXUS OPS backup and recovery

The release backup tool runs on the Docker host and writes under the ignored local .release-backups directory. On Windows it uses PowerShell 7 and grants access to the current user and SYSTEM. On Linux it uses a private directory and restrictive file permissions. Retain or transfer the bundle on authorized encrypted storage. It contains the environment, protected databases, encrypted n8n credentials, and the key needed to recover them.

## Create and verify a backup

1. Close the live gate, keep scheduled workflows inactive, and confirm that no relevant work or leases are in flight. Pause business writes for a recovery point spanning both databases and their file volumes.
2. Run `python scripts/release-backup.py backup` from the repository. Use the actual Python interpreter on Windows if the Microsoft Store alias takes precedence.
3. Record the emitted backup ID. Store an independent protected copy of N8N_ENCRYPTION_KEY with the recovery materials. The public summary contains only the identifier, size and timings.
4. Run `python scripts/release-backup.py verify --backup-id <generated-id>` to validate the manifest and perform a disposable recovery. Use `python scripts/release-backup.py drill` to create a backup and perform the same verification.

| Artifact | Recovery use |
| --- | --- |
| postgres.dump | PostgreSQL data, NEXUS OPS business history, native workflow definitions and versions, execution evidence, and encrypted n8n credentials. |
| postgres-roles.sql | PostgreSQL role definitions and memberships. Role passwords come from the protected environment and dashboard configuration during recovery. |
| espocrm.sql.gz and espocrm-files.tar.gz | The CRM database and data, custom, and client/custom application volumes. |
| n8n-files.tar.gz | Persistent n8n application files. Preserve permissions and the original encryption key. |
| environment and dashboard/ | Private Compose configuration, dashboard database credentials and operator verifiers. Local operator password files are included when present. |
| deployment.tar and manifest.json | Tracked deployment files from the recorded Git revision and per-file sizes and SHA-256 checksums. Create a new backup after the desired release commit to capture its exact deployment tree. |

The verification uses uniquely named disposable resources on an internal Docker network with no host ports. It selects a reserved test subnet because the workstation's default Docker address pools were exhausted. It verifies the historical CRM digest and closed gate, CRM table and Case counts, file hashes after extraction, credential decryption to the null device, and startup of EspoCRM and the dashboard against the restored databases. It stops and restarts disposable PostgreSQL and checks the dashboard's 503 and recovery. Cleanup targets the resources created by that invocation.

## Observed drill on 3 December 2026

The continuation session repeated the drill against disposable resources. It did not replace running volumes.

| Check | Result |
| --- | --- |
| Backup | **2.622 s**, 13 artifacts and **18,444,024 bytes** (`20261203T124551Z-b28536f1`). The live ledger remained through migration 056. |
| Isolated restore | **24.947 s** through restored application readiness. The CRM database contained **141 tables and 12 Cases**. File hashes matched for **31 CRM files** and **329 n8n files**. |
| Credentials and applications | n8n decrypted all **four** credential rows to the null device. EspoCRM's application check and the dashboard readiness check passed on the restored services. |
| Duplicate and concurrent intake | Two concurrent calls on the isolated restore returned one accepted and one duplicate outcome. They referenced the same email ID, with one persisted record. |
| Isolated DB outage and recovery | The dashboard returned its sanitized HTTP 503 after the PostgreSQL stop. Readiness returned after restart. The interval was **1.249 s**. |
| Historical safety | All **42** historical pending CRM rows retained their original checksum. The restored gate and cutoffs matched the source. The recovery target had no published external workflow or host port. |

## Replacement-host recovery

Restore to a new private target before changing a running environment. Use the archived deployment revision or a separately verified compatible release. Initialize PostgreSQL with a temporary administrator name distinct from restored roles, restore role definitions and the archive, and set application role passwords from authorized configuration. Initialize the CRM database and application login, restore its SQL, and unpack the persistent archives into their designated new volumes. Place dashboard runtime settings under a private ACL and retain the original n8n encryption key. Verify the historical checksum and closed gate, boot with loopback-only bindings, and compare health, credential usability, and native workflow state before considering cutover.

The script exercises these operations on one host in disposable resources. Cross-system point-in-time recovery, off-machine key escrow, backup signing, production cutover, and external failover remain outside the observed test. Ollama model layers are a cache outside the backup. Keep the documented image and model digests for rehydration.
