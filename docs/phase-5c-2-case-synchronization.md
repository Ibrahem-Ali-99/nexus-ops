# Phase 5C.2 — EspoCRM Case synchronization verification

Resumed from `696ff5db781362d72d10fdff7c8b484a161773db` on November 30, 2026. The previously published support rollout was retained. Native synchronization was verified against the local EspoCRM instance using explicitly scoped synthetic support tickets.

## Case access and field evidence

Authenticated native execution 1659 returned HTTP 200 for both the user endpoint and the marker-scoped Case lookup. The Case ACL reported Create Yes, Read Own, Edit Own, Delete No, and Stream No. The authenticated verification read confirmed that each of the four synthetic Cases belongs to the integration API user. A guarded delete probe on the owned synthetic Case in execution 1669 returned HTTP 403 with `No delete access.` No ACL was modified in this continuation.

Installed Case metadata confirmed the exact API names `cNexusFirstResponseDueAt` and `cNexusResolutionDueAt` as datetime, `cNexusSupportState` as enum with `open`, `in_progress`, `resolved`, and `closed`, and `cNexusSupportKey` as varchar with maximum length 255. The API creation and update evidence below verified both date fields and every lifecycle enum value. The Case entity has optimistic concurrency control and the API returned `versionNumber` on record reads.

## Persistence and update contract

Migration 044 extends the existing CRM queue and entity mappings for `support_ticket` and `Case`. The worker takes one explicit ticket ID, reads its latest held CRM handoff, and enqueues an immutable projection keyed by ticket, handoff revision and projection fingerprint. The existing queue, lease ownership, attempt ledger, exponential backoff, exhausted-review state, immutable audit and uncertain-create guard are reused. The compatibility sales batch claim excludes support Cases. Historical sales work is outside the support claim. The oldest unfinished projection for a ticket remains authoritative until it succeeds or is reviewed.

The inactive callable workflow `NxOpsPh52CaseSync` searches for the exact `cNexusSupportKey` value `nexus-ops:support-ticket:<id>`. Creation assigns the Case to the API user. The worker links existing mapped Account and Contact IDs when available, maps Critical to Urgent, and uses standard New, Assigned and Closed statuses alongside the precise custom support state. Deadlines are sent as UTC timestamps at second precision. Existing mapped relationships are reused. Work without a relationship mapping creates a Case with no new Account or Contact.

The worker compares remote values with its last successful projection, updates only changed integration-owned fields, and supplies EspoCRM's `X-Version-Number` for PUT. It rejects ambiguous keys, missing mapped Cases, ownership mismatches and divergent managed fields for review. Case descriptions and user-maintained fields are outside the update payload. Reply history and drafts remain in PostgreSQL. A reply gets its own durable reconciliation attempt, and an unchanged projection needs no PUT.

A POST whose outcome is uncertain permits exact-key reconciliation and blocks another POST while the Case is invisible. An update whose response is lost can be retried safely through the versioned comparison. Successful writes require authenticated field and owner read-back before local mapping completion.

## Native execution evidence

| Scenario | Execution IDs | Observed result |
| --- | --- | --- |
| Critical Case creation | 1660 | Ticket 23 created Case `6b0dc3d98564f495b` and mapping 22. HTTP 200 read-back confirmed Urgent, open, exact correlation, and both UTC deadlines. |
| Returning customer | 1661, 1678, 1691 | Ticket 24 created Case `6b0dc3dc3bf7d3cd1` and mapping 23. Case detail confirmed Account `6b0d5f7e9dda98c6b` and primary Contact `6b0d5f7ed0e6d2c66`, with the Contact also in `contactsIds`. The independent Contact read linked back to that Account. |
| Native reply and unchanged projection | Intake 1671, support 1674, worker 1676 | A third conversation message attached to ticket 23. Queue 328 succeeded against the same Case with action `unchanged`. |
| Lifecycle and reopened deadlines | 1680, 1683, 1685, 1687, 1688 | Ticket 23 advanced through Assigned/in_progress, Closed/resolved, Closed/closed, and New/open on versions 3–6. Reopen started SLA cycle 3 and persisted deadlines `2026-11-30 19:01:28` and `2026-11-30 22:46:28` UTC. The operator-entered description from execution 1663 was preserved. |
| Replay and simultaneous claims | 1665–1667, 1689, 1691 | Ticket 20 workers started 21 ms apart and overlapped. One created Case `6b0dc45333c77ec2f`, and the other returned no claim. Replaying the final ticket 23 revision also returned no claim. Exact-key reads found one Case per synthetic ticket. |
| Connection failure and uncertain creation | 1668, 1677, 1682, 1691 | An isolated unavailable port on the local CRM host exercised transient connection failure. The next actual native POST returned 200 for Case `6b0dc46c1b333c5c5`, then its response was deliberately discarded. A third attempt adopted the same Case through exact-key GET with no POST. Queue 326 recorded service_unavailable, timeout_uncertain, and succeeded, with audit events 136, 139, and 141. |
| Manual edit and stale version | 1662, 1664, 1675, 1678 | A synthetic operator edit set Case 24 priority to High. EspoCRM rejected a stale version update with HTTP 409 and reason `modified`. The worker later put queue 327 into conflict review with audit 137. GET confirmed the manual High value and Case version 2 were preserved. |
| Independent CRM read-back | 1691 | Four exact-key Case queries each returned one owned record with HTTP 200. Both related Account and Contact reads also returned HTTP 200. Primary and multiple Contact link evidence is from the Case detail endpoint in 1678. |

Recorded successful queue attempt latency was **21–125 ms** with **89 ms median** across nine successful attempts, including lookup-only outcomes. The three successful recorded create attempts took **98–125 ms** in this metric. The four lifecycle updates took **78–95 ms**. The first two full native Case runs took **208 ms** and **185 ms**. Queue timing begins after authentication and includes lookup, write when needed, and read-back before database completion.

## Regressions and remaining limits

- Repository/native parity passed for the worker's nodes, credential references, connections and settings. The worker and all test workflows are inactive. Gmail Ingestion, Telegram delivery and polling, recurring SLA monitoring and both CRM synchronization workflows remained inactive.
- The new rollback SQL regression explicitly invoked `claim_support_case_sync` and `finish_support_case_sync` and covered concurrent claims, uncertain creation, mapping snapshots, replay and held conflicts. Phase 5B.3 CRM, Phase 5C.1 support, and Phase 5C.2 escalation rollback regressions also passed. Migration reproducibility passed through 044 on fresh and legacy-upgrade databases, including data preservation and repeat execution.
- All 42 historical pending CRM queue rows retained digest `f49fd8d30c701933364f1216e0725afe`. The prior succeeded row retained `d90461f2b8b3c20cc70e28f122ff2ab0`. The five pre-existing synthetic notifications for ticket 23 remained terminal with zero delivery attempts and no sent timestamp.
- The worker is callable with a ticket ID. Automatic invocation and schedule activation remain disabled. Case 24 intentionally retains its synthetic conflict for audit. Access tests covered the integration user's own synthetic records and the role's Own settings. No other-owner record was used. A key duplicated outside this worker would require review.
