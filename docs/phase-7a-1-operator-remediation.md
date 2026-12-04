# Phase 7A.1 operator MCP setup and remediation register

Resume from `48451db36995ccc56794b0808a4bb6c7ccdeb8a1`. This document does not rotate credentials. Phase 7A.1 re-ran native document verification and the full regression runner; it does not repeat backup drills or restart-outage probes.

Verified 2026-12-03: Cursor namespace `user-n8n` is authenticated and `ready`. Unauthenticated `POST http://localhost:5679/mcp-server/http` still returns HTTP 401 with RFC 9728 metadata. Cursor **3.17.8**. Live gate closed (`live_enabled=false`, `email_floor=163`, `crm_floor=334`). Six external/scheduled workflows plus `NxOpsPh7ADoc` remain inactive.

Do not store MCP tokens, OAuth refresh material, or passwords in Git, `docs/`, or project `.cursor/mcp.json`.

## 1. Restore Cursor MCP (manual)

Reuse the existing instance MCP server. Do not add a second MCP process or Compose service.

**Preferred authentication:** n8n OAuth (authorization code + PKCE, dynamic client registration). The instance advertises:

- Resource: `http://localhost:5679/mcp-server/http`
- Authorization server: `http://localhost:5679`
- Bearer methods: HTTP `Authorization` header
- Grants: `authorization_code`, `refresh_token`
- Code challenge: `S256`
- MCP scopes include `workflow:read`, `workflow:write`, `workflow:execute`, `execution:read`

Cursor 3.17.8 Streamable HTTP MCP uses OAuth when protected-resource metadata is present. That matches this n8n 2.49.8 instance. A static `Authorization` header can be ignored if OAuth discovery succeeds, so do not rely on a pasted Bearer token as the first method.

### Path A — Cursor Settings UI (preferred)

1. Confirm n8n is healthy at [http://localhost:5679](http://localhost:5679) and sign in as the instance owner.
2. Open **Settings → Instance-level MCP**. Confirm MCP access is enabled.
3. Select **Connect**. On n8n 2.33+ this opens **Connect a client**.
4. Stay on **OAuth (recommended)**.
5. Set **Your client** to **Cursor**.
6. Use **One-click setup** if shown. Otherwise copy **Server URL** exactly: `http://localhost:5679/mcp-server/http`.
7. In Cursor: **Settings → MCP → Add new global MCP server** (or **Cursor Settings → Plugins → n8n** if the official n8n plugin is installed). Paste that URL. Do not enter a token in a tracked file.
8. When Cursor opens the browser, approve the n8n consent screen as the same owner account. Restrict **Allowed callback URLs** in n8n to the Cursor redirect if that control is present.
9. In Cursor MCP, confirm the server name (use `nexus-ops`) shows tools. Keep Gmail, Telegram dispatch/polling, CRM background recovery, SLA monitoring, and internal monitoring unpublished.
10. Tell the agent session that MCP is connected so native inactive workflow execution can proceed.

Optional plugin path: **Cursor Settings → Plugins → n8n → Install**, paste the same Server URL, then complete OAuth. The plugin is documented as storing no credentials.

### Path B — User `mcp.json` URL only (OAuth still used)

Edit `%USERPROFILE%\.cursor\mcp.json` (global, not the repository):

```json
{
  "mcpServers": {
    "nexus-ops": {
      "url": "http://localhost:5679/mcp-server/http"
    }
  }
}
```

Save, reload MCP in Cursor Settings, then complete the n8n browser approval. Do not put this file in the NEXUS OPS repo.

### Path C — API key fallback (only if OAuth fails on localhost HTTP)

1. In n8n **Connect a client**, open the **API key** tab. n8n shows the personal access token in full **once**.
2. Store it in a user environment variable, for example `NEXUS_OPS_N8N_MCP_TOKEN`, through Windows User environment variables. Do not write it into Git.
3. Use:

```json
{
  "mcpServers": {
    "nexus-ops": {
      "url": "http://localhost:5679/mcp-server/http",
      "headers": {
        "Authorization": "Bearer ${env:NEXUS_OPS_N8N_MCP_TOKEN}"
      }
    }
  }
}
```

4. Fully restart Cursor so it inherits the variable. `${env:NAME}` is the Cursor interpolation form.
5. If Cursor still starts OAuth and ignores the header, Path A is required. That is a known Cursor 3.x interaction with RFC 9728 discovery.

After any path: do not run live Gmail, Telegram delivery, or published schedules. Instance setting `mcp.autoExposeNewWorkflows` is currently **true**; that exposes new graphs to MCP search/edit, not activation. Keep activation and the live gate unchanged.

## 2. Remediation register

| ID | Finding | Severity | Evidence | Localhost applicability | Supported fix now | Operator action | Blocks localhost demo | Blocks broader production |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R3 | `.env` previously inherited Windows group ACLs | High (local rotated) | `.env` and `.dashboard-local` files now have inheritance disabled; operator + SYSTEM only. Eligible local secrets, `nexus_ops_app`, and EspoCRM admin were rotated. `N8N_ENCRYPTION_KEY` preserved. Gmail/Telegram/EspoCRM API not rotated: no git/runtime leak and no decrypted token inspection. | Prior copies of the old `.env` plus the database could still decrypt n8n credentials. That is continuity risk, not proof of theft. | No further localhost rotation. Production: rotate provider credentials only if off-host copies of the old key+DB cannot be ruled out. | No additional localhost action. | No for localhost demo. | Yes if old key+DB copies may exist off this host. |
| R2 | Gmail built-in OAuth defaults include modify and compose | High (reduced for localhost) | **Screenshot (28 Nov, NEXUS OPS):** view/search mail; view settings including filters and labels; send/modify/delete not shown. **Not confirmed:** Google scope URIs (absent from credential metadata; tokens not read). **Confirmed identifiers:** adapter defaults still `gmail.labels`, add-on compose/action, `gmail.modify`, `gmail.compose`. Native trigger still `Label_8285720738234938675`, `downloadAttachments=false`, unpublished. | Screenshot grant looks read-only. Reconnect with built-in defaults could still request modify/compose. | Do not revoke or reconnect in 7A. Keep ingestion unpublished. Before any activation, confirm URIs and use a client that cannot request modify/compose. | No localhost revoke. | No, while Gmail Ingestion stays inactive. | Yes, before any Gmail activation. |
| R1 | Remaining image advisory matches | Critical/High (advisory) | Trivy 0.76.2 counts unchanged. Applicability: `CVE-2026-137199` is Windows `cmd.exe`; Compose n8n is Linux (**not applicable** here). PostgreSQL/MariaDB/Ollama critical rows are bundled Go helper matches on current patches. EspoCRM `CVE-2026-6653` libxml2 has no Debian 13 fix. Dashboard 0C/53H monitor-class. | Loopback and closed gate reduce remote exposure. Local compromise and supply-chain risk remain. | No image upgrade in 7A. Accepted residual for localhost demo. Production still needs patched compatible images or signed acceptances. | Image upgrades remain a later change. | No for a closed-gate localhost demo with accepted residuals. | Yes, until patched images or signed acceptances exist. |
| M1 | Dashboard sessions are HTTP on loopback, single operator | Medium | FastAPI cookie session, CSRF, origin checks, and expiry were tested. No TLS. n8n executions remain readable to instance operators. | Anyone with local browser access to `127.0.0.1:5690` plus the operator password can use the session. | Keep host account lock-down. TLS and multi-user IdP are out of current architecture. Do not publish the port. | Restrict the Windows login and physical access. Rotate dashboard passwords with section 3. | No for a single-operator localhost demo. | Yes for any non-loopback or multi-user use. |

Abandoned executions 1776 and 1777 stay classified abandoned. Do not invent correlation.

## 3. Credential rotation preparation

Phase 7A.2 executed the local automated portion. Use this table for remaining manual work. Do not paste secret values into Git or chat.

| Secret | Location | 7A.2 | Rotate with |
| --- | --- | --- | --- |
| `POSTGRES_PASSWORD` | `.env` | done | `scripts/rotate-local-credentials.ps1` |
| `POSTGRES_NON_ROOT_PASSWORD` | `.env` / n8n container DB login | done | Same script. This is **not** the workflow credential `NEXUS OPS PostgreSQL`. |
| `NEXUS_OPS_DB_PASSWORD` | `.env` + n8n `postgres` credential | done in 7A.3 | `scripts/rotate-nexus-ops-app-password.ps1`; operator saved n8n credential |
| `N8N_ENCRYPTION_KEY` | `.env` | preserved | Do not rotate |
| `ESPOCRM_DB_ROOT_PASSWORD`, `ESPOCRM_DB_PASSWORD` | `.env` + `config-internal.php` | done | Same script plus `scripts/espocrm-sync-db-password.php` |
| `ESPOCRM_ADMIN_PASSWORD` | `.env` + EspoCRM user | done in 7A.3 | UI change then `scripts/sync-espocrm-admin-password.ps1 -ConfirmUiPasswordChanged` |
| n8n Telegram / Gmail / EspoCRM API | encrypted credentials | not rotated | Section 6 |
| Dashboard reporting and action | `.dashboard-local` | done | `init-dashboard.ps1 -Rotate` and `init-dashboard-actions.ps1 -Rotate` |
| MCP OAuth client | n8n user | left connected | Reconnect only if Cursor MCP fails after a later n8n owner-password change |

`N8N_HOST_PORT`, timezone, and role *names* are not secrets.

### Safe sequence (for a later approved change)

1. Confirm live gate closed, no in-flight executions or leases, external workflows inactive.
2. `python scripts/release-backup.py backup` and copy `N8N_ENCRYPTION_KEY` plus the bundle to offline storage.
3. Tighten `.dashboard-local` ACLs (directory already intended to be owner+SYSTEM via `init-dashboard.ps1`).
4. Stop `n8n`, `dashboard`, `espocrm`, `espocrm-daemon` (keep `postgres` and `espocrm-db` up for `ALTER USER`).
5. Rotate PostgreSQL and MariaDB passwords; write `.env` using `protect-local-environment.ps1` before writing bytes.
6. Rotate dashboard roles with the init scripts above.
7. Recreate application containers from the updated `.env`.
8. In n8n, update the PostgreSQL and EspoCRM credentials. Reconnect Gmail and Telegram only after provider-side rotation. Do not publish Gmail or Telegram.
9. Sign in to the dashboard and EspoCRM. Run `tests/phase-7a-invariants.sql` and dashboard smoke. Do not fetch live Gmail or send Telegram.
10. Rollback: restore the backup bundle onto **disposable** resources first; do not overwrite live volumes. If only `.env` is wrong, revert the file from the backup copy and recreate containers.

Verification after a future rotation: health of all seven services, historical digest `f49fd8d30c701933364f1216e0725afe`, cutoffs 163/334, inactive external workflows, dashboard 401 then successful local sign-in, n8n credential test connections without enabling Gmail polling.

## 4. Preservation (7A.1) and 7A.2 local rotation

7A.1 did not rotate credentials. 7A.2 rotated eligible local database and dashboard secrets only. No workflows were activated. No Gmail consent change, Telegram delivery, payment, image upgrade, or ATLAS changes were made. `N8N_ENCRYPTION_KEY` was preserved.

## 5. Phase 7A.1 verified evidence (2026-12-03)

| Check | Result |
| --- | --- |
| MCP connectivity | `user-n8n` ready. Used `get_instance_context`, `search_workflows`, `get_workflow_details` (`NxOpsPh7ADoc`, `canExecute=true`, `active=false`), `execute_workflow`, `get_workflow_execution`. |
| Native document run | Execution **1997**, mode `manual`, `success`, `2026-12-03T12:57:46.081Z`–`12:57:47.167Z`. Last node `Assert Sanitized Release Evidence`: `integrity=valid`, `guard_pages=1`, `ocr_pages=1`, `ocr=succeeded`, `text_present=true`. OCR text was not copied into this report. |
| Workflow state after run | `NxOpsPh7ADoc` inactive; `activeVersionId` null. Inactive set unchanged: `8Slynt5QWZyRplji`, `ewD5oN27OCwcmPAv`, `Pk4eQueT4LwS4ce7`, `NxOpsPh5D1CrmJob`, `NxOpsPh5C2SlaMon`, `NxOpsPh6C2Mon`. |
| Parity | `scripts/verify-workflow-parity.py`: 23 workflows `parity`, including `NxOpsPh7ADoc`. |
| Full regression | `scripts/verify-phase-7a.ps1` exit 0 (no `SkipMigrationReproduction`). Fresh DB `nexus_ops_mig_f_20261203145759_13748`, upgrade DB `nexus_ops_mig_u_20261203145759_13748`, both through version 56. Secret scan: 506 reachable blobs, 13 configured secrets, 8 runtime sources, zero findings. Adapter tests 5/5. |
| Seven services | `postgres`, `n8n`, `ollama`, `dashboard`, `espocrm`, `espocrm-daemon`, `espocrm-db` all healthy. Host binds unchanged. |
| Migration 056 checksum | Runtime ledger `8b8ed58813962a93f1abf0b76705c566e713fb620528a363fa279ba283cfa7ad`. |
| Historical CRM queue | 42 pending rows with `crm_sync_id<=64`, digest `f49fd8d30c701933364f1216e0725afe`. |
| Notification isolation | `live_eligible=0`, `leased=0` on `notification_outbox`. `tests/phase-7a-invariants.sql` exit 0 (legacy unscoped claims still denied). |
| Historical native | Executions **1995** (document) and **1996** (scoped CRM read) remain `success`; 1996 was not re-run. |

Remaining after 7A.3 sign-off: **R1** accepted residual on localhost (blocks production images), **R2** screenshot read-only recorded but scope URIs unconfirmed (blocks Gmail activation, not closed-gate demo), **R3** no provider rotation required for localhost (production hygiene if old key+DB copies exist), **M1** loopback HTTP (blocks non-loopback use). Do not start Phase 7B.

## 6. Phase 7A.2 verified evidence (2026-12-03)

### Credential classes

| Class | Examples | Exposure | 7A.2 action |
| --- | --- | --- | --- |
| Local Compose secrets previously in inherited-ACL `.env` | `POSTGRES_PASSWORD`, `POSTGRES_NON_ROOT_PASSWORD`, `ESPOCRM_DB_ROOT_PASSWORD`, `ESPOCRM_DB_PASSWORD` | Direct filesystem | Rotated. Database authentication verified over Compose/CRM networks. Old logins rejected. |
| Local dashboard files with inherited ACLs | reporting/action DB passwords, operator verifiers | Direct filesystem | Rotated. File ACLs now explicit owner+SYSTEM. Invalid dashboard password → HTTP 401; current reporting password → HTTP 204. |
| Business role used by n8n credential `NEXUS OPS PostgreSQL` (`URw4V80fVWyr4y6e`) | `NEXUS_OPS_DB_PASSWORD` / `nexus_ops_app` | In `.env` and encrypted n8n store | **Rotated in 7A.3.** Operator saved the n8n credential; native execution **1998** used it. |
| n8n encryption key | `N8N_ENCRYPTION_KEY` | In `.env` | **Preserved** (SHA-256 compared before/after). |
| EspoCRM UI admin | `ESPOCRM_ADMIN_PASSWORD` | In `.env`; app hash is inside the CRM volume | **Rotated in 7A.3.** UI change verified; `.env` synchronized. Previous password HTTP 401. |
| Encrypted provider credentials | Gmail `gmailOAuth2` `2yEULJ1Uj29qXZyD`, Telegram `2zmwfUwK2OZkEcrX`, EspoCRM API `IMQ5Kjb4kXJ7l0Uo` | Encrypted in PostgreSQL; decryptable if `.env` key + DB were copied | **Not rotated.** No automatic revoke. |

### Backup and runtime

| Check | Result |
| --- | --- |
| Pre-rotation backup | `20261203T130758Z-15fee7cc`, 13 files, 18,473,478 bytes, 2.631 s under `.release-backups` (ignored). |
| Seven services | All healthy after rotation. EspoCRM `bin/command app-check`: migrate/database/maintenance/cron OK. |
| MCP | `user-n8n` `get_instance_context` succeeded after n8n recreate. |
| Parity | 23/23 `parity`. |
| Invariants | `tests/phase-7a-invariants.sql` exit 0: digest `f49fd8d30c701933364f1216e0725afe`, floors 163/334, gate closed, no live-eligible notices or leases. |
| Images | Not upgraded. |

Rollback: restore that backup ID onto **disposable** resources first (`python scripts/release-backup.py verify --backup-id 20261203T130758Z-15fee7cc`). Do not overwrite live volumes from the bundle without a separate approval.

### Manual n8n PostgreSQL credential (stop boundary)

1. Confirm live gate closed and external workflows unpublished.
2. In n8n: **Credentials → NEXUS OPS PostgreSQL**. User must remain `nexus_ops_app`. Host `postgres`, database `n8n`.
3. Paste the current `NEXUS_OPS_DB_PASSWORD` from the protected `.env` only if a test connection fails. Do **not** change that password until you are ready to save this credential in the same change.
4. Save. Do not publish Gmail or Telegram.
5. Optional later rotation: generate a new `NEXUS_OPS_DB_PASSWORD`, `ALTER ROLE nexus_ops_app`, update `.env` with `scripts/protect-local-environment.ps1`, update this credential, then run `tests/phase-7a-invariants.sql`.

### Manual EspoCRM admin password (stop before this change)

Do this only after reading the stop boundary. The installed administrator password has **not** been changed.

1. Confirm the live gate is closed and Gmail/Telegram workflows stay unpublished.
2. Sign in at [http://localhost:5680](http://localhost:5680) as `admin`. Retrieve the **current** password from the `ESPOCRM_ADMIN_PASSWORD` line in the protected repository `.env`. Do not paste it into chat.
3. Open the top-right user menu → **Profile** → **Edit**.
4. Set **Password** and **Confirm Password** to the value after `ESPOCRM_ADMIN_PASSWORD=` in `.release-backups/phase-7a-3-espocrm-admin.next`. Do not use the rollback file.
5. Save. Do not open **Administration → API Users**. Leave `nexus_ops_api`, role **NEXUS OPS Integration**, and n8n credential `NEXUS OPS EspoCRM API` (`IMQ5Kjb4kXJ7l0Uo`) unchanged.
6. Sign out, then sign in again with the replacement password.
7. From the repository root, only after that sign-in succeeds:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\sync-espocrm-admin-password.ps1 -ConfirmUiPasswordChanged
```

That writes the same replacement into `.env` with owner+SYSTEM ACLs. Compose env does not reset an installed admin. Do not recreate services for this variable.

Do not run `bin/command set-password`, do not update MariaDB `user.password`, and do not run the sync script before the UI change. Rollback of the **pre-UI** state is the current `.env` value plus `.release-backups/phase-7a-3-espocrm-admin.rollback`.

### Manual EspoCRM API header used by n8n

1. In EspoCRM, rotate the API user's secret/header for the integration account.
2. In n8n, open **NEXUS OPS EspoCRM API** (`httpHeaderAuth`) and save the new header. Do not test against production records beyond a read of a synthetic Case if required later.

### Gmail OAuth (recorded; do not reconnect)

Screenshot evidence (28 November, NEXUS OPS): view/search email; view settings including filters and labels; send/modify/delete not shown. Exact Google scope URIs were **not** present in n8n credential metadata and were not read from tokens.

Confirmed adapter default identifiers on this image remain:

- `https://www.googleapis.com/auth/gmail.labels`
- `https://www.googleapis.com/auth/gmail.addons.current.action.compose`
- `https://www.googleapis.com/auth/gmail.addons.current.message.action`
- `https://www.googleapis.com/auth/gmail.modify`
- `https://www.googleapis.com/auth/gmail.compose`

Keep `8Slynt5QWZyRplji` unpublished. Do not revoke or reconnect in this sign-off. Before any later activation, confirm URIs and use a client that cannot request modify/compose.

### Telegram bot token

Rotate only at BotFather, then save **NEXUS OPS Telegram Bot**. Do not send a live message while the gate is closed.

### Vendor images (no upgrade)

| Image | Current pin | Available supported line (2026-12-03) | Applicability | Proposal (not applied) |
| --- | --- | --- | --- | --- |
| n8n `2.49.8` custom OCR image | 1C/49H including `CVE-2026-137199` | `2.50.6` on 2.x maintenance; v3.4.x is current stable | `cross-spawn` injection is **Windows cmd.exe**. Compose n8n is Linux. Residual: other high matches. | Rehearse `2.50.6` on a restored target; do not take `latest`/`stable` (now v3) without the n8n migration report. |
| postgres `18.7-alpine` | 1C/39H Go stdlib match | `18.7` is the current 18 patch; 19 is a major | Scanner match in helper binaries, not a newer 18.x fix | Stay on 18.7 until an 18.8+ image exists. Do not move to 19 here. |
| mariadb `11.8.10` | 1C/25H Go stdlib match | `11.8.10` is current 11.8 | Same class of scanner match | Stay. 12.x/13.x are different majors. |
| EspoCRM `10.0.11` OS-refreshed | 3C/149H; `CVE-2026-6653` libxml2; linux-libc-dev no fix | App `10.1.5` exists. Debian 13 still lists libxml2 vulnerable (`<no-dsa>`) | UAF in XML parse; EspoCRM parses XML. No Trixie package fix. | OS refresh already done. App upgrade to 10.1.5 needs CRM regression on a restore. Not done in 7A.2. |
| Ollama pinned digest | 1C/53H Go stdlib | GPU-compatible digest must be re-verified | Local model contract | Keep digest until a patched GPU image is rehearsed. |
| Dashboard Python 3.12 Trixie | 0C/53H | Monitor Debian | Remaining highs are monitor-class | No change. |

Loopback bindings and closed live gate reduce remote exposure. They do not make scanner-only rows “not present.”

### Operator follow-up

1. Store the new dashboard operator passwords from `.dashboard-local` in the password manager; they were rotated.
2. Complete Gmail grant inspection (R2) without activating polling.
3. Rotate EspoCRM API and Telegram when ready. `nexus_ops_app` and EspoCRM admin are done.
4. Schedule a restored-target n8n `2.50.6` rehearsal; keep v3 and EspoCRM 10.1.5 as separate approved upgrades.

## 7. Phase 7A.3 verified evidence (2026-12-03)

`nexus_ops_app` / `NEXUS_OPS_DB_PASSWORD` rotated. Operator updated n8n credential `NEXUS OPS PostgreSQL` (`URw4V80fVWyr4y6e`) and reported a successful connection test. `N8N_ENCRYPTION_KEY` unchanged.

| Check | Result |
| --- | --- |
| Pre-rotation rollback | Protected gitignored `.release-backups/phase-7a-3-pre-rotation.env` and `phase-7a-3-nexus-ops-app.rollback`. |
| TCP login | Previous password rejected; current password accepted as `nexus_ops_app`. |
| Native PostgreSQL | Inactive `NxOpsPh6C2Mon` manual run **1998**, `success`, `2026-12-03T13:35:21.042Z`–`13:35:21.933Z`. Last node `Record Internal Monitoring Sample` executed `nexus_monitor.evaluate` → `outcome=recorded`. Workflow remains unpublished. |
| Grants | 44 routine grants unchanged. Legacy unscoped claims denied; scoped notice/CRM claims and `nexus_monitor.evaluate` granted. Dashboard reporting/action privilege suites passed. |
| Parity | 23/23. |
| SQL regressions | `phase-7a-invariants.sql`, `phase-5b-3-crm-sync-regression.sql`, `phase-5d-1-orchestration-regression.sql`, `phase-6c-1-invariants.sql`, `phase-6c-2-monitoring-regression.sql` passed (rollback-only). |
| Gate and history | `live_enabled=false`, floors 163/334, digest `f49fd8d30c701933364f1216e0725afe`, `live_eligible=0`, `leased=0`. Inactive: Gmail ingestion, Telegram dispatch/polling, CRM job, SLA monitor, internal monitoring. |
| Services | All seven healthy. |

Do not activate Gmail or Telegram. Provider tokens were assessed and not rotated. Sign-off: [Phase 7A.3 completion](phase-7a-completion.md).

## 8. Phase 7A.3 EspoCRM administrator preparation (2026-12-03)

Stopped **before** changing the installed administrator password. Resume from `2ab51b0c8b1d9790832718ad8c39e85b18280aa4`.

| Check | Result |
| --- | --- |
| Account | `admin` id `6b0c866ec147cbe72`, type `admin`, active, password present, no API key. Authentication method `Espo`. Site URL `http://localhost:5680`. Token max idle 48 hours. 2FA not enabled. |
| Current password | `.env` `ESPOCRM_ADMIN_PASSWORD` authenticated `GET /api/v1/App/user` HTTP **200**, principal `admin`. |
| Replacement | Generated into protected `.release-backups/phase-7a-3-espocrm-admin.next` (owner+SYSTEM). Probe of that value returned HTTP **401**. Installed hash unchanged. |
| Rollback | `.release-backups/phase-7a-3-pre-espocrm-admin.env` and `phase-7a-3-espocrm-admin.rollback`. Gitignored. |
| `.env` | `ESPOCRM_ADMIN_PASSWORD` not rewritten. `N8N_ENCRYPTION_KEY` and `NEXUS_OPS_DB_PASSWORD` unchanged. Sync script exists but requires `-ConfirmUiPasswordChanged` after the UI step. |
| API principal | `nexus_ops_api` id `6b0c9df7830267030`, type `api`, `auth_method=ApiKey`, role **NEXUS OPS Integration**, API key present. Not modified. |
| Supported change path | EspoCRM 10.0.11 Profile → Edit → Password. Image `ESPOCRM_ADMIN_PASSWORD` applies only on empty volumes. CLI `bin/command set-password admin` is interactive and was **not** run. No SQL password write. |
| Gate | `tests/phase-7a-invariants.sql` exit 0. Seven services healthy. `bin/command app-check` migrate/database/maintenance/cron OK. |

Supported procedure documentation: [EspoCRM commands](https://docs.espocrm.com/administration/commands/) (`set-password` is interactive). Docker first-install admin variables: [EspoCRM Docker installation](https://docs.espocrm.com/administration/docker/installation/).

## 9. Phase 7A.3 EspoCRM administrator verification (2026-12-03)

Operator completed Profile password change, sign-out, and sign-in. `scripts/sync-espocrm-admin-password.ps1 -ConfirmUiPasswordChanged` then succeeded. The installed secret matched the full prepared assignment line (name plus value), not only the generated token; the protected `.next` file was rewritten to that installed secret before sync. Copy only the substring after the first `=` on later rotations. No password was printed or committed.

| Check | Result |
| --- | --- |
| Replacement admin | `GET /api/v1/App/user` HTTP **200**, type `admin`. `.env` matches `.release-backups/phase-7a-3-espocrm-admin.next`. |
| Previous admin | HTTP **401**. Distinct from `.env`. |
| ACLs | `.env`, `.next`, rollback, and pre-change env copy: owner + SYSTEM, inheritance disabled. |
| API principal | `nexus_ops_api` `6b0c9df7830267030` unchanged (`modified_at` 2026-11-29 21:49:43, `password_version` 1, `ApiKey`, role **NEXUS OPS Integration**). Admin `password_version` 2, `modified_at` 2026-12-03 13:44:46. |
| Native EspoCRM read | Inactive `NxOpsPh5C2CaseAcl` manual run **1999**, `success`, `2026-12-03T13:54:15.870Z`–`13:54:16.007Z`. Credential `NEXUS OPS EspoCRM API` (`IMQ5Kjb4kXJ7l0Uo`). `Read EspoCRM Case ACL` HTTP 200 as `nexus_ops_api`. Synthetic Case lookup HTTP 200, `scoped_matches=0`. Workflow remains unpublished. |
| Parity | 23/23. |
| Invariants | `tests/phase-7a-invariants.sql` exit 0: digest `f49fd8d30c701933364f1216e0725afe`, floors 163/334, gate closed, no live-eligible notices or leases. |
| Services | All seven healthy. Gmail, Telegram, images, and ATLAS unchanged. |

## 10. Phase 7A.3 final sign-off (2026-12-03)

See [Phase 7A.3 completion](phase-7a-completion.md). Google screenshot recorded as read-only-style consent. Scope URIs unconfirmed. Label `Label_8285720738234938675` still enforced. Provider credentials not rotated. Vendor applicability accepted for localhost. Invariants and 23/23 parity re-checked. Stopped before Phase 7B.
