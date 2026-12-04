# Phase 6A · Operations Command Center

The read-only dashboard runs at **[http://127.0.0.1:5690](http://127.0.0.1:5690)**. n8n remains the business automation engine. The dashboard reads approved PostgreSQL projections and local service status.

## Architecture

```text
Browser → 127.0.0.1:5690 → dashboard container
                           ├─ React + TypeScript assets
                           ├─ FastAPI operator session and JSON API
                           ├─ PostgreSQL reporting views as nexus_dashboard
                           └─ bounded local HTTP probes for n8n, Ollama and EspoCRM
```

The optional Compose profile is `dashboard`. A production frontend build and the API share a single unprivileged container and origin. The container uses a read-only filesystem and secret mount, drops Linux capabilities, and has no Docker socket. PostgreSQL has no published host port. EspoCRM's HTTP interface is reachable over the existing NEXUS OPS CRM frontend network. The dashboard is outside the CRM internal network. Its health panel reports EspoCRM's HTTP reachability and marks the private CRM database and daemon as unprobed. An external operator can verify Compose health independently.

The default dashboard port is 5690 and `DASHBOARD_HOST_PORT` can override it. The host binding remains `127.0.0.1`. The dashboard uses local HTTP. Host and session Origin checks are limited to the loopback interface. Keep this deployment local.

## Operator access and startup

From the repository root with PowerShell 7 and the NEXUS OPS PostgreSQL service running:

```powershell
.\scripts\apply-nexus-ops-migrations.ps1 -UpToVersion 48
.\scripts\init-dashboard.ps1
docker compose --profile dashboard up -d --build dashboard
```

On the verified instance the role and credentials are already provisioned. Open the dashboard URL and sign in using the operator password generated in `.dashboard-local/operator-password.txt`. The file is ignored by Git and restricted to the local operator and Windows SYSTEM. The container receives the database password and a salted PBKDF2-HMAC-SHA256 password verifier through a read-only mount. The operator password file stays outside that mount. Keep the password in the operator's password manager once retrieved.

The dashboard keeps one expiring, revocable operator session in process memory. The browser receives an opaque, HttpOnly, SameSite-Strict cookie scoped to `/api`. API responses use `Cache-Control: no-store`. Sign-in and logout require the same loopback origin, and repeated sign-in attempts are rate limited. Restarting the dashboard revokes the session. For credential rotation, stop only `dashboard`, run `init-dashboard.ps1 -Rotate`, then start the dashboard again. This generates both new local credentials.

## Data and permissions

Migration 047 creates the `nexus_reporting` schema and dedicated `nexus_dashboard` role. The bootstrap script enables login with a generated password. The role has schema usage and SELECT on two security-barrier views, `facts` and `support_deadlines`. It has no role memberships or access to n8n credential records and business source tables. The backend also connects with read-only transactions and bounded statement and connection timeouts.

The schema retains only approved dimensions, dates, internal reference IDs, status, and counts. The API omits sender and recipient addresses, subjects, bodies, model payloads, draft text, company and contact names, credentials, invoice amounts and sales budgets. Metric windows use Cairo calendar days. SLA deadlines reflect outstanding milestones on active tickets. Pending approvals exclude expired requests. Invoice reconciliation shows the latest result per invoice.

Known test sources and fixture identifiers map to `synthetic`. Approved post-cutoff Gmail provenance maps to `live`, and documented pre-cutoff records to `historical`. Migration 048 recognizes explicit legacy invoice test sources and fixture attachment IDs. Records with insufficient provenance remain `unattributed`. These are reporting categories. They do not control CRM enrollment or dispatch. Invoice and sales metrics report counts only.

## API

| Endpoint | Access and behavior |
| --- | --- |
| `GET /healthz` | Public on loopback. Minimal dashboard readiness. Returns 503 when the reporting view cannot be queried. |
| `POST /api/session` | Same-origin password sign-in. Returns 204 and a session cookie, 401 for invalid credentials, or 429 for a throttled attempt. |
| `GET /api/session` | Authenticated operator and access mode. |
| `DELETE /api/session` | Same-origin authenticated logout with session revocation. |
| `GET /api/overview` | Authenticated counts by metric/origin/outcome, dated email volume, overdue counts, and up to eight earliest outstanding milestones. Filters are `origin` and `days`. |
| `GET /api/activity` | Authenticated recent records. Filters are `origin`, `days` and `topic`. Pages are `page=1..1000` and `limit=1..100`. Responses include `has_next`. |
| `GET /api/health` | Authenticated status-only local service probes. |

`origin` accepts `all`, `live`, `synthetic`, `historical` and `unattributed`. `days=0` selects all time, and values from 1 through 365 select a rolling set of Cairo calendar days. The API validates filters and binds every external query value as a parameter. Invalid input returns a generic 422, and reporting database outages return a sanitized 503. Only session operations accept writes over HTTP.

## Verification

Verified December 2, 2026. The Compose service bound only to `127.0.0.1:5690`, and all six existing NEXUS OPS services and the dashboard were healthy. The API's all-time totals matched independent PostgreSQL counts.

| Metric | Persisted count |
| --- | ---: |
| Incoming email | 106 |
| Classifications | 102 |
| Routing attempts | 102 |
| Sales inquiries | 37 |
| Invoices | 105 |
| Approval requests | 29 |
| Support tickets | 27 |
| CRM queue records | 142 |
| Outbox notices | 55 |

The live origin filter returned two incoming emails, one sales inquiry, one support ticket, five CRM queue records and two notifications. Invoice provenance contained 101 synthetic, one historical and three unattributed records. At the verification snapshot, the SLA view counted 26 overdue tickets and 50 overdue milestones across all origins.

Chromium was exercised at 1440×1050 in light mode and 390×844 in dark mode. It showed 106 incoming emails, 23 qualified opportunities, 105 invoices and 27 tickets, then showed two emails under the live filter. Sign-in, sign-out, theme switching and live filtering passed with no browser exceptions. The mobile layout had no page-level horizontal overflow. Wide tables scroll within their panels. The locked JavaScript and Python dependency audits returned no known vulnerabilities.

The local smoke checks verify authentication and its rate limit, validation, same-origin requirements, an empty page, disjoint filtered pages, read-only HTTP methods, sign-out revocation and the absence of sensitive keys. The runtime's actual PostgreSQL login successfully queried both views and was denied email-body, outbox-payload and n8n credential reads and a base-table write. An isolated dashboard instance with networking disabled returned a sanitized 503 and showed the four unreachable services individually. The live stack stayed running throughout that test.

```powershell
.\tests\phase-6a-dashboard-smoke.ps1
Get-Content .\tests\phase-6a-dashboard-privileges.py -Raw |
  docker compose --profile dashboard exec -T dashboard python -
```

The live gate remains closed, both cutoffs are unchanged, and Gmail Ingestion, Telegram Dispatch and Polling, SLA Monitoring and CRM Background Recovery remain inactive. The 42 historical pending CRM rows retain checksum `f49fd8d30c701933364f1216e0725afe`. Phase 6A introduced no business controls or changes to existing business records.
