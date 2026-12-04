# Phase 5D.1 — Native sales and support orchestration

Resumed from `deb5c6191e9a5c95914efd954ff18dc1934bf0f7`. Verification took place November 30 and December 1, 2026. The [demonstration guide](phase-5d-1-demonstration.md) contains the two fresh envelopes and the activation, deactivation, and rollback procedure.

## Wiring and eligibility

Email Intake forwards the full normalized body and receipt time to the Business Router. The Router's sales branch creates the existing required sales lead anchor once and avoids the generic routing notification on that branch. Native Sales Lead Processing qualifies the inquiry and links it to the existing contact and organization. The support branch retains its existing ticket, conversation, and draft contract. It passes the durable ticket ID for an accepted issue or reply. The Gmail adapter passes trusted thread and message references through the ordinary email branch. Its attachment-first decision still directs a retrieved invoice attachment or a retrieval failure away from ordinary email classification.

Migration 045 registers eligible subjects from the durable sales audit and support Case handoff, within the persistence transaction. The orchestration registry tracks source lane, revision, and retry wake-up time. CRM writes still use the existing worker queues, leases, backoff, and mappings. A later invocation can finish an incomplete revision by subject ID. Unknown sources, pre-cutoff emails, and sales paths that would require an unresolved pre-cutoff CRM row are excluded. The installed cutoff is email ID 163 and CRM queue ID 334. Only opted-in, post-cutoff Gmail records with an eligible sender can join the live lane. The live gate remains closed. The synthetic lane requires the reserved source, message prefix and `.test` sender and can run only through an explicitly scoped callable or manual flow.

The recurring CRM selector and SLA schedule use live scope. The inactive Telegram dispatcher uses a provenance-checked claim. A notice must resolve to a post-cutoff live email before it can dispatch. Historical and unknown-provenance notices stay blocked without rewriting their history. The sales notification uses one key per qualified inquiry and gains the Lead reference when available. Critical and SLA notices gain the Case reference, including when an SLA event is created after the Case mapping. Review outcomes and response drafts remain internal.

## Published and inactive workflows

| Workflow | Native version | State |
| --- | --- | --- |
| Sales CRM worker | `0ad0b6c5-27d1-49e2-8177-1e069163ae76` | Published callable |
| Support Case worker | `e508370a-1689-41a3-a192-70d675d45810` | Published callable |
| Persisted CRM Orchestration | `2421eea9-517b-456f-bdcb-69f37c380ae4` | Published callable |
| Business Router | `fc2f52c8-fa17-411a-8f63-ff4d1e70c816` | Published callable |
| Email Intake | `6d468b05-0b79-4f95-ae6e-11e9bbae9fc4` | Published manual and callable |
| Gmail Ingestion | `e3300587-c97d-4273-b895-3145ccc826e4` | Inactive draft |
| Controlled CRM Background Recovery | `d63f674c-c524-43a2-a6d6-1d12770c4095` | Inactive draft |
| Support SLA Monitoring | `e3f438ff-8da8-46fd-928e-b8fab618918b` | Inactive draft |
| Telegram Notification Dispatch | `ea91148e-b334-4060-83ac-cfeebe4ff6d8` | Inactive draft |

The published chain was applied dependency-first. n8n confirmed 14 published workflows with manual or callable triggers and zero enabled external triggers. Telegram polling also remained inactive. All seven Phase 5D.1 exports matched native nodes, connections, settings, and activation state. The previous published Router and Intake versions remain available for rollback.

## Native end-to-end evidence

| Scenario | Native executions | Durable result |
| --- | --- | --- |
| Qualified new sales | Intake 1757, Router 1759, Sales 1760, orchestration 1761, CRM 1762–1765 | Inquiry 47, Lead 64, Contact 70 and Organization 18. The qualified projection completed all four CRM members. |
| Returning sales | Intake 1766, Router 1768, Sales 1769, orchestration 1771, CRM 1772–1774 | Inquiry 48 reused Contact 70 and Organization 18. It created distinct Lead 65 and its own Task. |
| Critical support | Intake 1727, orchestration 1735, Case 1736 | Ticket 32, Case `6b0dc7ab01f55c800`, Urgent and open, first response 13:45 UTC and resolution 17:30 UTC for the 13:30 UTC fixture. |
| Existing ticket reply | Intake 1740, orchestration 1749, Case 1750 | Reply appended to ticket 32 and reconciled against its existing Case. Both response drafts remained in review. |
| Routine support | Intake 1742, orchestration 1751, Case 1752 | Ticket 33 completed as a Normal-priority Case. |
| Ambiguous sales | Intake 1753, Sales 1756 | Inquiry 46 went to human review, with no CRM orchestration target. |
| Replay | Intake 1748 | The old email and classification were reused. A second business attempt or synchronization was unnecessary. |
| Concurrent envelope | CLI 1778 and 1779, overlapping published Intake children 1785 and 1787 | One request returned classification pending. The other completed one ticket 38 and one Case `6b0e9fe315224c319`. |
| CRM outage and recovery | CLI 1792, Intake 1793, orchestration 1797, Case 1798, recovery 1799–1801 | Real local CRM connection failure left ticket 39 recorded with retryable queue 448. After service restoration, the recovery workflow completed it by ticket ID without a second email and mapped Case `6b0ea018d97544046`. |
| SLA and outbox | Warning and replay through the scoped SLA monitor, CLI breach 1783, replay 1784, resolution 1803–1804 | Critical, first-response warning/breach, and resolution warning/breach rows 98, 100, 114, 115 and 116 all carried the Case reference. Each stayed terminal with zero delivery attempts. Warning replay added no event. |
| Attachment-first regression | Local native fixture executions 1780–1782 and durable ordering regression 1737 | The exact adapter/decision graph selected attachment-only for retrieved invoice and retrieval failure, and ordinary intake when no eligible attachment was present. The recovery-order regression blocked a correction after failed recovery. The adapter test supplied fixture attachment outcomes, with Gmail off. |

The qualified sales notifications 99 and 101 carried the distinct Lead references and each stayed terminal with zero delivery attempts. The durable audit includes `sales:inquiry:47:processed`, `sales:inquiry:48:processed` and support events 138, 139, 141, 174, 178 and 180. Queue 448 recorded both the outage and the successful attempt. All six final orchestration targets reached their requested revisions.

Authenticated EspoCRM execution **1802** made ten detail reads and ten correlation searches, all HTTP 200. Every correlation selected one record. The returning sales lineage reused Account `6b0dc7fcf1dfb2cde` and Contact `6b0dc7fd1be1a7830`. Both Leads carried Jasperline Research, and Task parent links identified the correct distinct Leads `6b0dc7fd3c375895d` and `6b0dc80788282415e`. The four Cases retained their exact keys, priorities and deadlines. The successful published sales envelopes took 4.175 and 4.250 seconds end to end.

## Regression and remaining limits

- The new rollback regression tested closed-gate behavior, scoped enrollment, idempotent completion, and suppression of synthetic and historical work even when the live flag is provisionally enabled inside the transaction. All Phase 5B.3 and Phase 5C.1/5C.2 rollback regressions passed. Fresh and legacy-upgrade migration checks passed through 045. All six NEXUS OPS services were healthy after the scoped CRM outage.
- All 42 historical pending CRM records retained digest `f49fd8d30c701933364f1216e0725afe`. The earlier succeeded row retained digest `d90461f2b8b3c20cc70e28f122ff2ab0`. Historical synthetic Telegram rows stay outside the guarded dispatcher.
- Earlier fixture runs exposed a missing body field in the Router trigger and a provider 409 from reusing a person name with a different synthetic address. The body handoff was corrected and the successful published tests used a fresh identity. The provider conflict remains in review as evidence.
- The first post-restart CLI probe used asynchronous child calls, which outlived the CLI process. n8n retained two stale execution entries, 1776 and 1777, and one synthetic classification claim without a routing or CRM target. The successful concurrency rerun kept both CLI parents alive through completion. No further work was assigned to the abandoned fixture.
- Live ingestion, scheduled sweeps, and Telegram delivery remain disabled. A separately authorized live session can use the operator procedure in the demonstration guide.
