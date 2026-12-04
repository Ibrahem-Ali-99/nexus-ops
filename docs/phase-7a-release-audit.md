# Phase 7A release audit

Scope is the existing NEXUS OPS feature set through Phase 6. This evidence applies to the audited localhost deployment. Unresolved vendor advisories and credential checks gate broader release.

## Prioritized findings

| Severity and state | Evidence and business impact | Remediation and verification |
| --- | --- | --- |
| Critical · accepted residual (localhost) | Image scan matches remain. Applicability: n8n `CVE-2026-137199` is Windows `cmd.exe` (Compose n8n is Linux). PostgreSQL, MariaDB, and Ollama critical rows are bundled Go helper matches on current patches. EspoCRM libxml2 has no Debian 13 fix. | No upgrade in 7A. Localhost demo may proceed with residuals accepted. Broader release still requires patched compatible images or signed acceptances. [Completion report](phase-7a-completion.md) |
| High · fixed | The environment file inherited Windows group ACLs that permitted local reads and edits. | Restricted access to the current operator and SYSTEM and verified byte-for-byte preservation and Compose access. Secret generation now protects the file before writing it. Prior access cannot be reconstructed. Rotate the affected local credentials under a separate approved change before broader release. |
| High · fixed | PDF processing child programs inherited the n8n worker environment. OCR allowed large rendered pages and gave each page a fresh timeout. | Restricted child environment, private temporary directories, capped rendering dimensions and a single document deadline. Rejected invalid inputs in adapter tests and exercised the tracked scanned fixture. |
| High · reduced | The credential-bearing Telegram polling adapter could accept noncanonical connection details and inherited the request helper's redirect defaults. | Enforced the canonical HTTPS origin and root path, checked token format and disabled redirects. A stub transport verified success and sanitized error behavior without provider traffic. |
| High · fixed | Secret bootstrap omitted the business database password. The Windows migration launcher put it in a Docker argument. Schema and migration ledger could commit separately. | Added secret generation, passed the password through the expected process environment, and recorded the ledger in the same transaction as schema changes. A fault-injection test rejected the ledger insert and confirmed schema rollback. |
| High · fixed | The workflow database role could still execute retired global CRM and notification claims even though the managed graphs use scoped or guarded claims. A failing legacy assertion selected an unrelated held notice inside its rollback transaction and included its expired callback identifier in the diagnostic. | Migration 056 removed the two legacy runtime grants and retained the scoped grants. Direct calls as the runtime role now fail with insufficient privilege. The legacy tests select only their own fixtures and print only SQLSTATE on failure. The affected approval 75 was expired and notice 119 was unsent and ineligible. No lease or business mutation survived the failed transaction. |
| High · reduced (localhost) | Google Account third-party access for NEXUS OPS (28 November screenshot) shows view/search mail and view settings including filters and labels, with send/modify/delete not displayed. Exact Google scope URIs are still absent from n8n credential metadata. Adapter defaults still include gmail.modify and gmail.compose. Native label `Label_8285720738234938675` remains enforced. | Keep Gmail unpublished. Do not reconnect with built-in defaults. Confirm URIs before any activation. [Completion report](phase-7a-completion.md) |
| Medium · open | Dashboard sessions are single-operator on localhost HTTP. Historical n8n artifacts may contain raw workflow data accessible to instance operators. | Verified expiry, origin, CSRF, role boundaries and API redaction. Keep the host and local operator account restricted. Define native retention and per-person access before wider use. |
| Medium · documented | Default Docker pools were exhausted. PostgreSQL and MariaDB snapshots are taken separately. | The drill uses its own internal test subnet. Quiesce business writes for a coordinated recovery point and maintain separate backup and encryption key storage. [Backup and restore runbook](phase-7a-backup-and-restore.md) |
| Medium · retained | Native executions 1776 and 1777 are abandoned. Some earlier telemetry lacks a durable business correlation. | Preserve historical evidence with the existing abandoned and unlinked classifications. No correlation was inferred. |

## Architecture and trust boundaries

- Compose exposes only the dashboard, n8n and CRM web service to loopback. PostgreSQL, MariaDB and Ollama have no host port. MariaDB is on the internal CRM network. The dashboard has a read-only filesystem and configuration mount, dropped capabilities, and no Docker socket.
- The native workflow audit covers intake, Gmail filters, attachment and PDF checks, local strict-schema Ollama inference, approval and replay, CRM, SLA, recovery, and monitoring. Credential-bearing CRM nodes use the internal EspoCRM API. Inactive workflows and the production live gate remain separate controls.
- PostgreSQL reporting and action logins have distinct grants. Approval decisions, CRM leases and retries, and support SLA transitions use persisted transactional boundaries. React renders ordinary JSX text. FastAPI uses fixed probe targets, parameterized statements, validated identifiers, response redaction, and explicit localhost origin checks.
- The model proposes structured extraction and has no payment or transport authority. Prompt-injection and uncertainty fixtures exercise downstream review behavior. They cover the tested cases and outcomes. Native operators retain the platform's own access to stored executions.

## Reproducible verification

1. Use the NEXUS OPS Compose project and leave external workflows unpublished. Take a current backup before replacing services.
2. Run `pwsh -File scripts/verify-phase-7a.ps1 -Python <Python executable>`. It checks the live gate and historical digest, scans reachable Git blobs, reproduces migrations and ledger rollback, runs rollback-only database suites, compares managed native workflows, builds the frontend and verifies the dashboard in Chromium.
3. Run `pwsh -File scripts/verify-restart-persistence.ps1 -ProbeOutages` in an approved local maintenance window. It checks for active executions and leases, verifies all seven services after restart, and probes controlled Ollama and CRM unavailability through real local endpoints.
4. Run the inactive native synthetic document fixture from its manual trigger. Use the scoped read-only synthetic Case verification for the current CRM credential and preserve the prior native retry evidence.
5. Run `python scripts/release-backup.py drill` with the audited images present and record the output. Preserve private backup materials outside Git.

The Git scanner checks exact configured local secrets and common token patterns in reachable Git blobs. Its coverage excludes unreachable history, other clones, raw image layers and encrypted artifacts. Scope changes and fresh vendor verification remain release checklist items.

## Native n8n MCP in Cursor

The instance MCP endpoint is the existing Streamable HTTP server at `http://localhost:5679/mcp-server/http`. An unauthenticated POST returns HTTP 401, which is reachability with required authentication rather than a down service. Cursor's user MCP file currently has an empty `mcpServers` map, so this session has no native MCP workflow tools until an operator pastes the n8n MCP access token locally. Exact steps: [Continuation checklist](phase-7a-continuation.md). Do not commit the token.

## Dependency and image scan

npm's advisory service reported zero findings for the dashboard lockfile. pip-audit reported zero advisories across 16 pinned Python distributions. Docker Scout required sign-in. The fallback was the checksum-verified Trivy 0.76.2 binary and its public advisory DB. The scan covered six distinct NEXUS OPS images for seven services because the two CRM services share an image. Counts are advisory/package matches and can repeat an advisory across packages. [Trivy release](https://github.com/aquasecurity/trivy/releases/tag/v0.76.2) · [Docker Scout CLI](https://docs.docker.com/reference/cli/docker/scout/cves/)

| Local image | Before critical / high | After critical / high | Remaining action |
| --- | ---: | ---: | --- |
| Dashboard | 2 / 100 | 0 / 53 | The compatible Python 3.12 Trixie base and fixed libzstd package removed the reported fixable items in this scan. Monitor Debian updates for remaining rows. |
| EspoCRM web and daemon | 8 / 319 | 3 / 149 | The same EspoCRM application version now uses an updated Debian layer and Apache 2.4.71. The remaining critical entries are libxml2 CVE-2026-6653 and two linux-libc-dev entries without a listed fix in this image. Check applicability and retest a supported image. |
| n8n | 1 / 49 | 1 / 49 | CVE-2026-137199 in cross-spawn is a remaining vendor dependency finding. Evaluate a supported n8n upgrade on a restored target and reverify custom nodes, credentials and workflow parity. |
| PostgreSQL | 1 / 39 | 1 / 39 | A bundled Go standard library produced the critical advisory match. Verify binary applicability and update to a compatible upstream image. |
| MariaDB | 1 / 25 | 1 / 25 | A bundled Go standard library produced the critical advisory match. Verify binary applicability and update to a compatible upstream image. |
| Ollama | 1 / 53 | 1 / 53 | A Go standard-library match remains. Verify a patched GPU-compatible image with the existing local model and native inference contract. |

The scan has no claim about exploitability or complete vulnerability coverage. It does not cover the Docker Desktop host, GPU driver or browser binaries. The remaining vendor image updates require their own compatibility and migration checks.

## Release checklist

- [x] Closed live gate, inactive external and scheduled workflows, protected historical checksum, and scoped data-access controls.
- [x] Local secret ACL, Git and runtime checks, baseline and final image scans, and targeted host, application and migration safeguards.
- [x] Disposable logical and file-volume recovery with credential proof, application startup, and database outage recovery.
- [x] Verified local service persistence, workflow parity, Chromium and database regression evidence.
- [x] Record remaining critical/high package applicability for localhost (accepted residual). Compatible-image rollout remains a production gate, not a 7A demo gate.
- [x] Rotate local Compose, dashboard, `nexus_ops_app`, and EspoCRM admin secrets. `N8N_ENCRYPTION_KEY` preserved. Gmail, Telegram, and EspoCRM API assessed; not rotated (no leak evidence).
- [x] Record Google-side screenshot consent (read-only-style UI, 28 November). Exact OAuth URIs remain unconfirmed; Gmail stays unpublished.
- [ ] Complete remote backup custody, cross-system recovery validation, access governance, URI-confirmed Gmail client, and patched images before authorizing wider exposure.

## Observed reliability and safeguards

| Check | Result |
| --- | --- |
| Restart persistence | All seven existing Compose services returned healthy in **21.11 s**. The PostgreSQL business and migration signature, CRM table inventory, local Ollama model inventory, polling offset, and stale execution metadata matched before and after. |
| Controlled outages | Ollama and EspoCRM became unavailable through their actual local endpoints and returned to the expected probe states in **8.01 s** and **9.77 s** respectively. These are stop-to-recovered-probe intervals. |
| File processing | Native execution **1995** remains `success` from the earlier authenticated MCP run. This continuation could not re-execute it: Cursor had no n8n MCP token, and `n8n execute` cannot bind a second process while the service occupies port 5679. Repository/native parity for inactive `NxOpsPh7ADoc` was confirmed. |
| CRM credential and endpoint | Native execution **1996** remains `success` and was not repeated. Write timeouts, uncertain create and duplicate handling were covered by the rollback suites and earlier native evidence. [CRM recovery evidence](phase-5b-3-crm-synchronization.md) · [Support Case evidence](phase-5c-2-case-synchronization.md) |
| History and isolation | The live gate remained closed and the cutoffs remained **163** and **334**. All **42** historical pending rows retained checksum **f49fd8d30c701933364f1216e0725afe**. No unexpected leases or dispatch-eligible notices were observed. Historical executions 1776 and 1777 remained abandoned. |
| Secret detection | The continuation scan checked **491** reachable blobs against **13** current local secrets and token signatures, with zero matches. The bounded check of seven service log streams and native execution metadata reported zero matches. Raw n8n execution data and external provider grants were outside those scans. |
| Disaster recovery | A **2.622 s** backup and **24.947 s** isolated restore covered migration 056, both databases and persistent files. Four n8n credentials decrypted to the null device. EspoCRM and the dashboard started, concurrent synthetic intake produced one record, and the dashboard recovered after an isolated PostgreSQL outage. [Restore evidence](phase-7a-backup-and-restore.md) |
