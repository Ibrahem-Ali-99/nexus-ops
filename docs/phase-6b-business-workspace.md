# Phase 6B · Business Management Interface

The existing React and FastAPI dashboard now serves an eight-route read-only workspace at [http://127.0.0.1:5690](http://127.0.0.1:5690). The Phase 6A container, operator session, database login and design system are reused. n8n remains the business automation engine. [Operator setup and foundation](phase-6a-operational-dashboard.md)

## Workspace routes

| Route | Reporting coverage |
| --- | --- |
| `/` | Compact summary, email volume and classification charts, business outcomes, outstanding SLA milestones, notification eligibility and recent activity. Freshness shows the query snapshot time and latest selected record. |
| `/inbox` | Searchable intake records and detail timelines containing classification, priority, attachment state, routing outcomes, structured failure codes and links to persisted business records. |
| `/finance` | Invoice currency and amounts, supplier, invoice number, validation, reconciliation and approval state. Record evidence includes extracted lines, purchase order and receipt matching, discrepancy codes and quantities, approval history and extraction attempts. |
| `/sales` | Inquiry and Lead references, qualification, approved customer and organization labels, declared budget and timeline, contact interaction metadata, follow-up tasks and durable CRM states and references. Qualified amounts are grouped by currency and provenance. |
| `/support` | Ticket priority, category, state, SLA milestones, customer, Case reference, conversation metadata, escalation records and response drafts. |
| `/review` | Pending or review-state approvals, invoice discrepancies, sales qualification, support association review, CRM review and draft review. Rows carry reasons, age, state and related-record links. |
| `/monitoring` | Read-only CRM queue records and attempts, notification delivery evidence and processing errors. Health represents local reachability. CRM database and daemon remain marked unprobed in the dashboard and have independent Compose health checks. |
| `/audit` | Searchable allowlisted audit records and links back to the originating email, invoice, approval, inquiry, ticket, CRM queue record or notice. |

The default live filter is explicitly labeled as controlled demonstrations. The date and origin filters follow navigation within the browser tab. Direct record links preserve the selected record's provenance, and timeline sections can be paged independently. Invoice amounts display their currency and origin. Sales budget totals combine only records of the same origin and currency. These remain invoice amounts and declared budgets.

## Reporting and privacy

Migrations 049 and 050 add the `workspace`, `workspace_events` and `opportunity_summary` projections. The existing `nexus_dashboard` role has SELECT on these and the two Phase 6A views. It can execute narrowly scoped reporting helpers for label validation and dispatch eligibility. It has no source-table access or reporting write grants.

Reports include shaped business fields and internal references. Operator-facing customer and supplier names use constrained display labels. The API excludes private email subjects, sender addresses, raw bodies, provider message identifiers, unrestricted model outputs, raw execution or audit payloads, and credentials. Conversation history shows processing metadata. Only the exact known static draft templates can appear as previews. Other draft text stays private, with the review-required state visible.

Outbox eligibility uses persisted notification provenance, the live gate, attempt limit, availability time and lease. It distinguishes eligible, isolated, deferred, leased, blocked, held and terminal work. The reporting calculation makes no claims or deliveries. Any provenance outside known sources is marked unattributed. Processing-error reporting uses stored business attempts and structured codes. Native n8n execution payloads remain outside the reporting surface.

## API contract

All workspace reads require the existing operator session and return JSON with `Cache-Control: no-store`. `origin` accepts `live`, `synthetic`, `historical`, `unattributed` and `all`. `days` accepts 0 for all time or 1–365 Cairo calendar days.

| Endpoint | Parameters and result |
| --- | --- |
| `GET /api/overview` | Existing groups, trend and SLA data plus `delivery` eligibility counts and `snapshot.refreshed_at` / `snapshot.latest_at`. |
| `GET /api/workspace/{resource}` | `origin`, `days`, `search` (120 characters), `status`, `page` (1–1000), `limit` (1–100). Returns `items`, `page`, `limit` and `has_next`. Each item has the resource, internal ID, timestamp, origin, state, title and approved attributes. |
| `GET /api/workspace/{resource}/{record_id}` | `section`, `page` and `limit`. Returns `record`, section counts and a paginated `events` list. Missing records return 404. |
| `GET /api/opportunities` | `origin` and `days`. Returns qualified opportunity count and declared budget sum per origin and currency. Decimal sums are strings. |

Allowed resources are `email`, `invoice`, `sale`, `ticket`, `review`, `approval`, `crm`, `notification`, `error` and `audit`. Search covers approved displayed fields and references. Filter values and IDs are bound parameters. Invalid inputs return a generic 422. A database outage returns a sanitized 503. The business routes accept GET only.

## Chromium screenshots

Full-page captures use the local authenticated workspace on December 2, 2026. Desktop is 1440×1000 in light mode and mobile is 390×844 in dark mode. Finance captures use synthetic records to show populated invoice data. The other major pages use the live demonstration filter.

| Page | Desktop | Mobile |
| --- | --- | --- |
| Overview | [Desktop](phase-6b-screenshots/desktop-overview.png) | [Mobile](phase-6b-screenshots/mobile-overview.png) |
| Email Inbox | [Desktop](phase-6b-screenshots/desktop-inbox.png) | [Mobile](phase-6b-screenshots/mobile-inbox.png) |
| Finance | [Desktop](phase-6b-screenshots/desktop-finance.png) | [Mobile](phase-6b-screenshots/mobile-finance.png) |
| Sales | [Desktop](phase-6b-screenshots/desktop-sales.png) | [Mobile](phase-6b-screenshots/mobile-sales.png) |
| Customer Support | [Desktop](phase-6b-screenshots/desktop-support.png) | [Mobile](phase-6b-screenshots/mobile-support.png) |
| Human Review | [Desktop](phase-6b-screenshots/desktop-review.png) | [Mobile](phase-6b-screenshots/mobile-review.png) |
| System Monitoring | [Desktop](phase-6b-screenshots/desktop-monitoring.png) | [Mobile](phase-6b-screenshots/mobile-monitoring.png) |
| Audit Log | [Desktop](phase-6b-screenshots/desktop-audit.png) | [Mobile](phase-6b-screenshots/mobile-audit.png) |

[Invoice line detail](phase-6b-screenshots/desktop-invoice-detail.png) · [Support draft detail](phase-6b-screenshots/desktop-support-detail.png)

## Verification

- The Phase 6A smoke and privilege regression checks passed. Phase 6B API paging and direct PostgreSQL counts agreed for 106 intake records, 105 invoices, 37 sales inquiries, 27 support tickets, 142 CRM queue rows, 55 notifications and 29 approvals. The workspace projected 142 review entries and 855 audit entries.
- Detail checks confirmed email 211 → ticket 42, its conversation and draft, and Case `6b0ebcc6f0e3b7cb3`. Sales inquiry 50 returned USD 18,000 as a declared budget. Synthetic invoice 102 returned line evidence. CRM record 498 returned an attempt timeline, notice 133 was sent and terminal, and a live audit search linked the new-issue event to ticket 42. A synthetic processing error was visible under the synthetic filter.
- Chromium exercised all eight pages in both layouts, direct detail reload, cross-record navigation, evidence filtering, search and pagination. No viewport overflow or unexpected browser/API errors were recorded. An intercepted 503 displayed the sanitized error and the read-only reload restored the table.
- All seven Compose services were healthy. The reporting migration ledger reached 050, the gate stayed closed with cutoffs 163 and 334, external and scheduled workflows stayed inactive, and the 42 historical pending CRM records retained checksum `f49fd8d30c701933364f1216e0725afe`.

Run the checks from the repository root:

```powershell
.\tests\phase-6a-dashboard-smoke.ps1
.\tests\phase-6b-workspace-smoke.ps1
Get-Content .\tests\phase-6a-dashboard-privileges.py -Raw |
  docker compose --profile dashboard exec -T dashboard python -
npm --prefix dashboard install --no-save --package-lock=false playwright-core
node tests/phase-6b-browser.mjs
```

The browser check uses local Chrome and the provisioned operator password file. `CHROME_PATH`, `NEXUS_DASHBOARD_URL` and `NEXUS_SCREENSHOTS` can override its defaults.
