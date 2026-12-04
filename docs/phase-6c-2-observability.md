# Phase 6C.2 monitoring and operational analytics

Open [System Monitoring](http://127.0.0.1:5690/monitoring) in the localhost Operations Command Center. Health, Performance, Failures, Traces, Executions, Incidents and Records use the same operator session, workspace navigation and provenance filters.

## Measures and sampling

| Measure | Definition |
| --- | --- |
| Throughput | Count of persisted incoming emails by Cairo receipt day and durable routing outcomes by Cairo completion or last update day. The daily view shows the latest 14 days with activity in the selected cohort. |
| Routing effectiveness | Automated and human-review outcomes among routes with a usable recorded outcome. Approval or review evidence categorizes the outcome as human review. A failed or unfinished route stays outside that denominator. |
| Business outcomes | Invoice match and exception rates use invoices with a reconciliation result. Sales qualification uses recorded inquiries. CRM queue success uses succeeded, retryable-failure and review queue rows. Support priority uses persisted ticket priorities. Duplicate prevention counts recorded processing and invoice deduplication events. |
| Stage reliability | Successful and failed observations among those with an outcome. Retries are the observations with an attempt number greater than one divided by all represented attempts. Routing retains the latest attempt row and its prior failures in audit. Notification outbox retains the latest dispatch state and count. Those two rates describe the available observations rather than an exhaustive attempt log. |
| First-pass timing | Persisted intake to successful routing, first Gmail attachment evidence to first-pass document validation, or persisted intake to durable notification delivery for a linked CRM chain with first-pass evidence. Time before the first persisted boundary can include unobserved work. |
| Full elapsed timing | Provider receipt to durable notification delivery where the outbox links a delivered sales or support notice to the original Gmail and a CRM reference. This interval includes mailbox delay, any upstream interruption and downstream waiting. |
| Active timing | Stored classification, sales and support inference milliseconds, invoice extraction and CRM attempt milliseconds, routing claim to completion, and final notification claim to durable send. |
| Queue waiting | Persisted intake to first classification claim, enqueue to first CRM claim and enqueue to first notification claim when the first claim timestamp is still identifiable. |
| Recovery | Start to finish of a completed, scoped Phase 6C.1 recovery receipt. This timing excludes elapsed time before an operator starts recovery. |
| SLA | Met and missed first-response and resolution milestones, grouped by deadline date. Unexpired, unfinished milestones and cycles closed before a deadline without an outcome have separate counts. Reopened cycle history uses persisted prior deadlines and lifecycle events where available. |

Latency is in milliseconds at the API. Worker-reported timing must be positive to count as a stopwatch sample. Continuous percentiles require 3 samples for median, 20 for p95 and 100 for p99. Suppressed values are null in the API and shown as a dash in the workspace. Empty cohorts have zero counts or no rows, with no implied success or latency. Date filters apply to each measurement's observation boundary and use Africa/Cairo dates. Provenance distinguishes controlled live demonstrations, synthetic tests, historical data and unattributed records. The indicators contain measured counts and elapsed time. Monitoring thresholds are configurable demonstration policy.

## Data and controls

Migrations 053–055 add narrowly granted PostgreSQL reporting views. The reporting role has no telemetry write grants, business table access, provider message identifiers, raw n8n payloads or monitoring ledger access. The existing operational action role still authorizes exact record recovery. The failure page links the operator to that existing capability.

Business traces are joined by persisted email IDs, exact Gmail attachment references, document and approval keys, CRM target membership and notification event keys. The public trace reference is an internal ID. Shared CRM rows may appear in several legitimate business traces and count once in performance samples. Unlinked and ambiguous evidence remains separate. n8n execution details are limited to metadata. Only an execution ID durably recorded with a business event or recovery links to a business trace. A platform-native success can represent successful handling of a business failure.

Pipeline states come from attempts, audit and durable queue records. Native errors and explicitly canceled or crashed runs remain visible. Old incomplete CLI executions are marked abandoned after one day. Active workflow state comes from `scripts/snapshot-monitor-workflows.ps1`, which reads the supported n8n CLI and atomically writes an allowlisted, timestamped snapshot under the existing read-only dashboard mount. It contains only workflow IDs, labels and states. The dashboard marks it stale after 15 minutes and leaves missing checks unprobed. The script runs on the host with existing operator access. There is no Docker socket in the dashboard.

Direct probes check PostgreSQL, n8n, Ollama, EspoCRM HTTP reachability and the dashboard API. HTTP errors outside a probe's expected response set are degraded, and failed connections are unavailable. Last successful direct checks are kept in the running dashboard process. EspoCRM without credentials can confirm reachability. The isolated CRM database and daemon remain unprobed from the dashboard.

The native **NEXUS OPS | Internal Monitoring Evaluation** workflow (`NxOpsPh6C2Mon`) probes fixed local endpoints and invokes `nexus_monitor.evaluate` with its execution ID. Its five-minute schedule stays inactive. The database owner configures thresholds, observation windows, minimum spacing and consecutive samples. Routing failures, eligible aged CRM and notification backlog, overdue live routing claims and degraded local HTTP probes are monitored. One incident can be open per signal. Repeated execution IDs are idempotent. A healthy sample resolves the open incident. The disabled `nexus_monitor.outbox_intents` view prepares unique opening and recovery event keys for future integration with the existing outbox. No n8n node enqueues or delivers them.

## Reporting API

All routes require the existing operator session. Date and origin arguments use the existing `days` and `origin` controls. Lists accept bounded `page` and `limit`.

| Path | Response |
| --- | --- |
| `GET /api/monitoring/summary` | Outcome cohorts, Cairo throughput, measured latency and samples, observed retries and SLA milestones. |
| `GET /api/monitoring/queues` | Queue state by eligibility, oldest age, expired leases and exhausted retries. |
| `GET /api/monitoring/traces` | Filtered internal correlation references, association and provenance. |
| `GET /api/monitoring/traces/{trace}` | Paginated stages, attempt or execution references, sanitized error categories, audit indicators and links. |
| `GET /api/monitoring/failures` | Failed and abandoned business stages with current queue eligibility. Optional `stage` and correlation `search`. |
| `GET /api/monitoring/executions` | Native status, mode, observed times, retry relationships and durable trace when available. Optional `state`. |
| `GET /api/monitoring/incidents` | Internal incidents and current threshold sample freshness. |
| `GET /api/monitoring/workflows` | Last supported CLI snapshot, with explicit freshness. |
| `GET /api/health` | Direct service probe results and last successful check timestamps. |

## Verification on 2 December 2026

| Check | Observed evidence |
| --- | --- |
| Native monitoring | Manual n8n execution **1993** completed in **720 ms** at **18:06:50.012 Cairo time**. The n8n and Ollama health probes returned HTTP 200. The unauthenticated EspoCRM probe returned HTTP 401 and confirmed reachability. The sampler persisted seven observations, with zero open incidents and zero monitoring outbox rows. Final verification run **1994** recorded a second sample in **630 ms**. Nodes, connections, settings and inactive state matched the repository export at native version `8debd802-f00d-41f7-bdce-528bab20af88`. |
| Trace and failure data | The support trace `email:211` linked Gmail intake, classification, routing, ticket 42, Case synchronization and notification delivery. Exact references `email:196` and `email:197` contained both document and approval evidence. Synthetic CRM row 499 exposed its earlier failure and the later durable recovery. Executions 1776 and 1777 were reported as abandoned. An invalid trace returned 422, a missing trace returned 404, and an empty search showed no rows. |
| Counts and latency | PostgreSQL and the API agreed on **120 email records**, including **two controlled live records**. Classification had **48 positive stopwatch samples**, median **1,112.5 ms**, and p95 **8,909.3 ms**. Its p99 was suppressed. Invoice extraction had **124 positive samples**. Both live inferred timings and both live notification delivery timings remained individually measured with percentiles suppressed. |
| Live boundary checks | The support email's provider receipt-to-delivery interval was **118.792 s**. The sales interval was **22 min 28.247 s**, including the earlier failure and recovery before its first durable intake. From persisted intake to delivery the two intervals were **36.970 s and 127.539 s**, respectively. The two final notification claim-to-delivery intervals were **322.7 ms and 471.6 ms**. The monitored scoped recovery timing covers a different boundary. [Live orchestration and recovery evidence](phase-5-completion.md) |
| Failure and security tests | A private loopback HTTP fixture exercised healthy, degraded and unavailable responses, and preserved the last successful timestamp through an outage. Snapshot tests exercised absent, current, stale and invalid metadata. Rollback tests opened one incident after consecutive bad probes, deduplicated continued failure, and recorded recovery. Neither intent reached the outbox. Both database roles retained their previous boundaries and raw n8n payloads stayed inaccessible to reporting. |
| Deployment and preservation | All seven Compose services were healthy. All six external or scheduled workflows in the closure check were inactive. The live gate stayed closed with cutoffs **163** and **334**, and the **42** historical pending CRM rows retained checksum `f49fd8d30c701933364f1216e0725afe`. There were zero active CRM, notification and Telegram polling leases and zero dispatch-eligible notifications. Eleven stale routing claims appear in the all-origin operational snapshot. They are distinct from current live worker leases. |

Chromium verified desktop **1440×1000** and mobile **390×844** interactions with provenance, filtering, an empty search, trace drill-down, abandoned executions and dark theme. It reported zero unexpected console errors or HTTP failures. Full-page captures are available for [health](phase-6c-2-screenshots/desktop-health.png), [performance](phase-6c-2-screenshots/desktop-performance.png), [failures](phase-6c-2-screenshots/desktop-failures.png), [traces](phase-6c-2-screenshots/desktop-traces.png), [trace detail](phase-6c-2-screenshots/desktop-trace-detail.png), [executions](phase-6c-2-screenshots/desktop-executions.png), [incidents](phase-6c-2-screenshots/desktop-incidents.png), and [queue records](phase-6c-2-screenshots/desktop-records.png). Mobile captures cover [health](phase-6c-2-screenshots/mobile-health.png), [performance](phase-6c-2-screenshots/mobile-performance.png) and [failures](phase-6c-2-screenshots/mobile-failures.png).

The API smoke suite compared all nine authenticated reporting paths with PostgreSQL evidence and the supported workflow snapshot. The migration runner verified all 55 installed checksums and reproduced fresh initialization, repeated execution and the legacy upgrade in temporary databases. Native metadata remains empty until n8n creates its own tables. The Phase 5 CRM, support, orchestration and Gmail routing regressions, Phase 6A and 6B dashboard smoke suites, Phase 6B Chromium regression and Phase 6C.1 isolation checks passed.

## Current limits

Native execution retention and prior workflow instrumentation determine trace coverage. Raw node data is outside the reporting surface. Historical timestamps can establish elapsed time while leaving some individual stages unobserved. A retry can supersede the active routing row and a notification's earlier claim timestamp can be overwritten. The workflow snapshot and internal incident evaluations require manual runs in this phase. A full n8n or PostgreSQL outage is visible in live reachability checks, while its durable incident recording depends on the sampler and datastore being available. For CRM eligibility, a candidate still depends on orchestration and the existing worker policy. Monitoring adds no new recovery control, activation path or delivery transport.
