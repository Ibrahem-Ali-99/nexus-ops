# Phase 7A continuation checklist

Use this file to resume Phase 7A without repeating completed work. Update the status column after each verified step. Do not mark a step complete from documentation alone.

Recovered starting point for this continuation:

- Git branch `master` at `c0556b7978b3aa29a47a74d99d4d8c104cb9a876` (Phase 6 close).
- Phase 7A existed only as uncommitted working-tree changes. Those artifacts were preserved.
- All seven Compose services were healthy. Host bindings: n8n `127.0.0.1:5679`, EspoCRM `127.0.0.1:5680`, dashboard `127.0.0.1:5690`. PostgreSQL, MariaDB, and Ollama have no host port mapping.
- Migration ledger included version **056** (`056_nexus_ops_phase_7a_retire_unscoped_claims.sql`).
- Inactive workflow `NxOpsPh7ADoc` was already installed. Prior-session native executions **1995** and **1996** existed as `success` and are historical evidence, not a substitute for a re-run after later edits.
- Cursor MCP catalog did not include the n8n server. `POST http://localhost:5679/mcp-server/http` returned HTTP **401**, so the process is reachable and requires instance authentication.

Phase 7A closed at `48451db36995ccc56794b0808a4bb6c7ccdeb8a1`. Phase 7A.1 is `62cfd7060cd5f08ffa9eea09900f104071210706`. Phase 7A.2 rotated eligible local Compose and dashboard secrets, preserved `N8N_ENCRYPTION_KEY`, and stopped at n8n/Google/Telegram/EspoCRM-admin credential boundaries. Image upgrades, live Gmail, Telegram delivery, and ATLAS remain stopped.

## Operator MCP configuration (manual)

Prefer n8n OAuth, not a token in Git. Exact UI steps, fallbacks, and the remaining-finding register: [Phase 7A.1 operator remediation](phase-7a-1-operator-remediation.md). Authenticated MCP is connected in this workspace (`user-n8n`, namespace ready).

## Checklist

| ID | Task | Status | Evidence |
| --- | --- | --- | --- |
| C1 | Recover Git, artifacts, and constraints | complete | Working tree preserved; HEAD Phase 6; live gate and historical digest checked by `tests/phase-7a-invariants.sql`. |
| C2 | Durable continuation file | complete | This document. |
| C3 | Runtime, volumes, networks, migrations | complete this session | Seven healthy services; volumes `nexus-ops-*`; networks default, `espocrm_frontend`, internal CRM; ledger 001–056. |
| C4 | Cursor n8n MCP | complete Phase 7A.1 | Authenticated namespace `user-n8n` ready. `get_instance_context`, `search_workflows`, `get_workflow_details`, `execute_workflow`, and `get_workflow_execution` succeeded. Unauthenticated POST remains 401. |
| A | Architecture and findings register | recovered; keep current | [Release audit](phase-7a-release-audit.md) and [7A.1 operator remediation](phase-7a-1-operator-remediation.md). |
| B | Security tests and Git/runtime secret scan | complete; re-verified 7A.1 | Full runner: 506 reachable blobs, 13 configured secrets, 8 runtime sources, zero matches. Adapter, CSRF/session, and dashboard privilege suites passed. |
| C | Restart, outage, and held-record checks | complete this session | Seven services healthy in **21.11 s** with an unchanged signature. Ollama **8.01 s**, EspoCRM **9.77 s**. Invariants held after restart. |
| D | Isolated backup and restore | complete this session | Drill backup **2.622 s** / **18,444,024** bytes; restore **24.947 s**; isolated DB recovery **1.249 s**. |
| E | Consolidated regression entry point | complete; re-run 7A.1 without skipping migrations | `scripts/verify-phase-7a.ps1` exit 0. Isolated DBs `nexus_ops_mig_f_20261203145759_13748` and `nexus_ops_mig_u_20261203145759_13748` through version 56. Atomic ledger, SQL/adapters, 5/5 Node adapter tests, dashboard build, 23-workflow parity, HTTP/workspace/reporting smoke, Chromium. Runtime 056 checksum `8b8ed58813962a93f1abf0b76705c566e713fb620528a363fa279ba283cfa7ad`. |
| F | Release-blocking code fixes already in tree | complete this session | Unscoped claims revoked; OCR/Telegram/PDF hardening; atomic ledger; secret ACL; EspoCRM OS refresh; Windows 5.1 runner compatibility. |
| N1 | Native synthetic document workflow | complete Phase 7A.1 | Manual MCP `execute_workflow` on inactive `NxOpsPh7ADoc` → execution **1997**, `status=success`, `2026-12-03T12:57:46.081Z`–`12:57:47.167Z`. Assert node only: `integrity=valid`, `guard_pages=1`, `ocr_pages=1`, `ocr=succeeded`, `text_present=true`. Workflow remains inactive (`active=false`, `activeVersionId` null). Historical **1995** still `success`. |
| N2 | Native scoped CRM read | historical 1996 only | Execution **1996** remains `success`. Not re-run in 7A.1 (document graph was the outstanding native verify). |
| R1 | Remaining vendor image advisories | accepted residual for localhost; blocks production | `CVE-2026-137199` not applicable to Linux n8n. Current PG/MariaDB patches retained. libxml2 has no Debian 13 fix. No image upgrade. |
| R2 | Confirm Gmail consent grant | screenshot recorded; URIs unconfirmed | 28 Nov NEXUS OPS UI: view/search mail and view settings/filters/labels; no send/modify/delete shown. Adapter defaults still include modify/compose. Do not reconnect. Keep ingestion unpublished. |
| R3 | Rotate credentials after inherited ACL | localhost complete; provider tokens not rotated | No leak evidence for Gmail/Telegram/EspoCRM API. Encryption-key continuity remains a production hygiene item. |
| R4 | Commit Phase 7A after verification | complete | `48451db36995ccc56794b0808a4bb6c7ccdeb8a1`. |
| R5 | Commit Phase 7A.1 evidence | complete | `62cfd7060cd5f08ffa9eea09900f104071210706`. |
| R6 | Commit Phase 7A.2 rotation tooling and register | complete | `230621ab32d3a391dac3987d0573f9bb8fc372aa`. |
| R7 | Commit Phase 7A.3 `nexus_ops_app` rotation | complete | `2ab51b0c8b1d9790832718ad8c39e85b18280aa4`. |
| R8 | Prepare EspoCRM administrator rotation | complete | Replacement stored; operator applied it in the EspoCRM UI. |
| R9 | Verify EspoCRM administrator rotation | complete | `5fb413a505e64686acec86ddf6493586b893145b`. Native execution **1999**. |
| R10 | Phase 7A.3 security sign-off | complete after this commit | [Completion report](phase-7a-completion.md). Localhost demo ready; production not ready. Stopped before 7B. |

## Commands

```powershell
# Integrity and regressions (use a real interpreter; avoid the Microsoft Store python stub)
pwsh -File scripts/verify-phase-7a.ps1 -Python "$env:LOCALAPPDATA\Python\bin\python.exe"

# Restart and controlled local outages (maintenance window)
pwsh -File scripts/verify-restart-persistence.ps1 -ProbeOutages

# Disposable backup and restore (does not replace running volumes)
& "$env:LOCALAPPDATA\Python\bin\python.exe" scripts/release-backup.py drill

# Local secret rotation (preserves N8N_ENCRYPTION_KEY; stops before n8n provider credentials)
powershell -NoProfile -File scripts/rotate-local-credentials.ps1
```

## Constraints that remain in force

Live gate closed. Email floor 163. CRM floor 334. Historical pending CRM rows: 42, digest `f49fd8d30c701933364f1216e0725afe`. No live Gmail retrieval, Telegram delivery, outbound customer mail, payments, public endpoints, or ATLAS changes.
