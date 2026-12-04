# Phase 6C.1 operational actions

The existing [Operations Command Center](http://127.0.0.1:5690) now supports scoped decisions and recovery requests. The reporting role and its read-only transactions are unchanged. n8n remains the automation engine.

## Authentication and authorization

- The reporting password still opens the reporting workspace. A distinct action password opens the same workspace with scoped controls. Local provisioning uses `scripts/init-dashboard-actions.ps1` after the reporting setup and migrations. The password stays in the ignored, ACL-restricted local operator directory. The dashboard container reads the PBKDF2 verifier and a separate database password from its existing read-only runtime mount.
- The service runs on loopback HTTP with an eight-hour, opaque `HttpOnly` and `SameSite=Strict` session cookie scoped to `/api`. Login rotates the current session. Logout invalidates it. The process holds one active session. Login has a two-second throttle, and the action interface accepts at most 20 submissions in a rolling minute.
- Each POST requires an approved local origin, a matching session CSRF token, explicit confirmation and validated input. Each operation also requires a current database grant for the exact resource and record ID. The PostgreSQL owner manages time-limited grants in `nexus_action.scope`. Values are `approval`, `human_review`, `ticket`, `crm`, `routing` and `notification`. Provisioning grants zero business records. The runtime roles cannot grant or extend access.
- The separate `nexus_dashboard_action` database role receives two narrowly scoped RPC grants. Reporting keeps its approved views and has no action RPC access. The dashboard cannot invoke either native recovery worker RPC, read the private audit notes or write base tables. The action RPC uses a fixed search path and parameterized input. The existing n8n database role receives only the new recovery preparation and receipt RPCs from this phase.
- The transaction checks authorization and record eligibility, locks the affected business row and compares an opaque version before acting. A UUID submitted with identical inputs returns its original outcome. Reuse with different inputs conflicts. The same transaction writes an append-only operator event. Reporting exposes actor, event, time, outcome, note presence and recovery state. Notes remain private.

## Action contracts

| Endpoint | Contract |
| --- | --- |
| `GET /api/session` | Returns `read_only` or `scoped_actions`. |
| `GET /api/actions/{resource}/{record_id}` | Returns available actions and up to 20 sanitized audit events. An action session also receives a CSRF token and an opaque version when available. |
| `POST /api/actions/{resource}/{record_id}` | Requires `X-Nexus-CSRF` and JSON fields `action`, `version`, `request_key`, `note` and `confirmed: true`. The note limit is 500 characters. Decisions and recorded lifecycle events require eight or more characters, with an optional note for starting work. |

The POST returns 200 for a completed change, 202 for a queued or held recovery request, 403 for authorization or CSRF failure, 409 for stale, terminal, expired, ineligible, concurrent or conflicting submissions, and 422 for invalid input. A missing session returns 401 and throttling returns 429. The UI refreshes the detail after the transaction commits and shows its audit reference. The ordinary refresh control reads subsequent native recovery receipts.

| Resource | Supported transitions and controls |
| --- | --- |
| Approval | Pending internal requests can be approved, rejected or sent for further review. The transaction shares the Telegram row lock and the existing business decision applicator. The authorized recipient policy must match the request. Approval records internal follow-up. |
| Human review | Acknowledge a pending generic review and resolve it once in progress. The operator note and prior events stay in history. |
| Support | Start, record a first response that occurred outside the dashboard, resolve, close or reopen. The existing SLA lifecycle function owns timestamps, history, reopened cycles and CRM handoffs. Recording a response creates SLA evidence. Unsent response drafts remain under human review. |
| CRM queue | Request recovery for the oldest unfinished, retryable, post-cutoff support Case row with no lease and attempts remaining. The runner checks the grant, version, queue, backoff and existing orchestration eligibility again. |
| Processing | Request recovery for a retryable operations routing attempt without a linked business record or approval. The existing Business Router owns the attempt limit and durable outcome. |
| Notification | An exact grant, approved recipient, eligible provenance, transient failure and no existing send evidence permit a held recovery request. It leaves the outbox and transport state unchanged. |

The inactive **NEXUS OPS | Dashboard Scoped Recovery** workflow (`NxOpsPh6C1Rec`) accepts one positive `request_id` at its manual trigger. Run it from authenticated n8n after an operator requests recovery. It rechecks eligibility, calls the existing CRM orchestration or Business Router for the scoped record, and records the durable result. Its only input is the recovery request ID. A worker failure retains its request evidence. Existing business workers still enforce their original leases, retries and deduplication.

## Verification on 2 December 2026

| Area | Observed evidence |
| --- | --- |
| Approval and review | Synthetic approvals 84, 85 and 86 ended approved, rejected and further review, each with one business decision event. Expired 87 and recipient-mismatched 88 had zero business decision events. The API verified UUID replay, changed-input rejection, a terminal record, CSRF, origin enforcement, reporting-only authorization, and session revocation. Review 10 was acknowledged and resolved. |
| Cross-channel concurrency | Both PostgreSQL sessions waited on synthetic approval 92. The native callback resolver execution `1992` ran from 15:43:05.400 to 15:43:05.600 Cairo time and accepted the rejection. The dashboard attempt ran from 15:43:05.471 to 15:43:05.604 and returned HTTP 409 `terminal`. Approval event 143 is the single decision. The synthetic harness reused the live parser and atomic resolver nodes. It contains no Telegram transport nodes. |
| Support and browser | Synthetic ticket 43 recorded start, first response, resolution, closure and reopening to cycle 2. A stale pre-transition version was rejected. Chromium interacted with the controls at 1440×1000 and 390×844. Cancel and the unchecked first-response confirmation made zero action requests. Desktop start and mobile resolution each returned HTTP 200. No page exceptions, unexpected console errors or failed action requests occurred. |
| Routing recovery | Request 16 retried routing attempt 153 in native execution `1984`, followed by Business Router `1985`. The parent completed in 408 ms. The durable recovery receipt completed in 217 ms. |
| CRM recovery | Request 15 retried support Case row 499 for ticket 44. Native executions `1986`, `1987` and `1988` were the recovery runner, CRM orchestration and Case worker. The parent completed in 1.590 s and the durable recovery receipt in 1.358 s. The second queue attempt succeeded. The authenticated exact correlation lookup returned HTTP 200 with zero matches. The write and read-back each returned HTTP 200 for Case `6b101e7ba8146a4fa` and correlation `nexus-ops:support-ticket:44`. PostgreSQL recorded the durable Case mapping. |
| Security and data isolation | All four new business RPCs were invoked. Runtime role checks denied base table access, arbitrary writes, raw credentials, private audit and cross-role RPC use. Audit update and delete were refused, and truncate was blocked. Twenty identical terminal submissions shared audit receipt 23. The next attempt returned HTTP 429. A rollback-only authorized notification scope produced a held request and left its outbox row ineligible. Synthetic notice 134 remained ineligible. |
| Services and workflow parity | All seven Compose services reported healthy. Both added inactive workflow exports matched installed nodes, connections, settings and active status. The live gate stayed closed. The email and CRM cutoffs remained 163 and 334. The 42 historical pending rows retained digest `f49fd8d30c701933364f1216e0725afe`. The final checks found zero dispatch-eligible notifications and zero unresolved CRM, notification or polling leases. |

The installed migration runner verified versions 001–052. The repository migration suite passed fresh initialization, repeated execution and the legacy upgrade with the original sentinel intact. The Phase 5B.3, 5C.1, 5C.2 Case and escalation, 5D.1, and 5D.4 database regressions passed in rollback transactions. The three Phase 5D.4 Gmail routing unit tests and the Phase 6A and 6B dashboard smoke suites passed. The scoped fixtures used no Gmail retrieval or Telegram delivery. The temporary grants were revoked after testing, and their business records and audit evidence were retained.

## Current scope

Recovery runs are manual and single-record. Sales CRM recovery, non-operations routing failures, and notification redelivery have no dashboard executor. The dashboard can record authorized held notification requests while the transport is disabled. Operator authentication is a single localhost credential and session rather than per-person identity management. Review actions cover the generic human-review queue and existing eligible approvals. Draft transmission, customer replies, payments, workflow activation and external scheduling remain outside the interface.
