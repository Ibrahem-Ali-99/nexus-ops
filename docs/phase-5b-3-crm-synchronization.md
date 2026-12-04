# Phase 5B.3 — Reliable Automated EspoCRM Synchronization

Native verification on November 30, 2026 resumed from `43c063f64e4acee44c1b03f56ab87fb21c4e8ef8`. The authenticated NEXUS OPS MCP session could read the n8n instance, execute inactive workflows for testing, and retrieve their results. All six NEXUS OPS services reported healthy before verification and after the scoped fault tests.

## Workflow and database contract

- n8n workflow `NxOpsPh5B3CrmSync` is inactive, has 14 nodes, and accepts a single explicit inquiry ID per call. The regression parent `NxOpsPh5B3Test01` calls the native Sales Lead Processing workflow, then runs four scoped CRM passes.
- Migration 039 limits both claiming and expired-lease handling to records belonging to the qualified inquiry. It allows one unfinished entity at a time in Account, Contact, Lead, Task order. A leased, deferred, or reviewed parent blocks its dependent entities.
- Migration 040 makes evidence of an uncertain create survive later lookup failures. A unique, matching correlation record can be adopted. An empty lookup after an uncertain create schedules another lookup without a POST. Exhausted attempts require review. A mismatched or ambiguous record requires review.
- EspoCRM requests use the existing encrypted `NEXUS OPS EspoCRM API` credential and internal `http://espocrm/api/v1` endpoint. The API user owns all four entity types under the existing Own ACL. The Contact carries `accountId`, each Lead carries the company's `accountName`, and each Task carries `parentType=Lead` and the matching `parentId`.
- The Lead POST uses EspoCRM's per-request duplicate-check override after a scoped correlation lookup. EspoCRM returned HTTP 409 for the second valid Lead with the same customer name and email in execution 1490. The override permits legitimate repeat inquiries while the local lease and CRM correlation marker guard against duplicate creates. Account, Contact and Task retain EspoCRM's duplicate checks. [EspoCRM CRUD reference](https://docs.espocrm.com/development/api/crud/)
- The workflow preserves CRM-side edits by routing a differing record to review during recovery. Completed records are skipped on resubmission. The system keeps mappings, attempt telemetry, lease state, retry timestamps and immutable audit events in PostgreSQL.

## Native evidence

| Check | Executions | Observed result |
| --- | --- | --- |
| New customer | 1482, Sales 1483, CRM 1484–1487 | Inquiry 32, Lead 47, Contact 27. Account, Contact, Lead and Task created over HTTP 200. Queue IDs 93, 90, 92 and 97 received mappings 6–9 and audit events 51, 53, 55 and 57. |
| Returning customer | 1488, 1490, 1513, 1523 | Inquiry 33 reused Contact 27 and Account mapping 6. The original Lead 409 remains in attempt history. Retrying queue row 115 after the correction created the distinct Lead and row 120 created its follow-up Task. |
| Duplicate replay | 1494, 1495, CRM 1497–1500 | Original inquiry 32 replayed. All CRM calls returned `no_claim`. |
| Concurrent identical submissions | 1540–1542, CRM 1545–1552 | Native executions 1541 and 1542 began 12 ms apart and overlapped for 2.692 s. Both resolved to inquiry 40, local Lead 55 and Contact 35. The first persisted exactly one mapping per entity, IDs 18–21. The other returned four `no_claim` results. |
| Partial recovery and injected loss after successful POST | 1519, 1525, 1529, CRM 1531–1534 | Scoped Account POST actually returned HTTP 200 and record `6b0d60b5cdcea8309`. Discarding that result at the normalization boundary produced `timeout_uncertain` on queue row 194. The next run adopted that same Account by GET without a POST. The parent then completed Contact, Lead and Task. |
| Actual CRM outage | 1518, 1524 | Stopping the EspoCRM web container produced `service_unavailable` and a retry timestamp on row 184. Starting it restored authentication and the retry created the Account. |
| Actual POST timeout | 1538, 1539 | An authenticated synthetic Contact POST against the paused EspoCRM web container timed out at 15,000 ms. Identity and empty lookup outputs were pinned to isolate the live POST. After unpause, GET located the committed Contact `6b0d615a5eca56326`. The retry mapped it with no second POST. Queue 170, audit events 116 and 118. |
| 401 and 403 | 1520, 1521 | The unauthenticated entity read returned 401, recorded as `authentication` on row 199. The existing encrypted credential's restricted Role read returned 403, recorded as `authorization` on row 204. Both went to review with no retry scheduled. |
| Manual CRM edit and conflict | 1522, 1528, 1535, 1537 | A synthetic Account's name changed via authenticated PUT after a lost response. The next run recorded `conflict` on row 209, audit 112. HTTP GET confirmed the operator-edited name was preserved. |
| Lease exclusion, expiry and absent marker | 1526, 1527, 1536 | A second worker saw no claim while row 189 was leased. An intentionally expired lease wrote abandoned-attempt audit 103 and entered backoff. The next eligible read found no CRM record and recorded attempt 2, audit 114, without issuing a POST. |

Authenticated REST read-back execution 1537 returned HTTP 200 for nine synthetic records using the same encrypted credential. It asserted the correlation markers and the relationships below. Execution 1553 repeated the nine record reads and ran ten correlation searches. Each search returned exactly one record, including all four entities from the concurrent submission and the Contact recovered after the timed-out POST.

| EspoCRM entity | CRM ID | Relationship |
| --- | --- | --- |
| Account | `6b0d5f7e9dda98c6b` | Company Meridian B3 b3native1130 |
| Contact | `6b0d5f7ed0e6d2c66` | Account ID `6b0d5f7e9dda98c6b` |
| First Lead | `6b0d5f7f02fbdbe8b` | Company name Meridian B3 b3native1130 |
| First Task | `6b0d5f7f2404550d5` | Lead parent `6b0d5f7f02fbdbe8b` |
| Returning Lead | `6b0d6058a0a5940a2` | Company name Meridian B3 b3native1130 |
| Returning Task | `6b0d60c0a354959f3` | Lead parent `6b0d6058a0a5940a2` |

## Latency, parity and preservation

- First synthetic submission took **7.666 s** end to end, including Sales Lead Processing and four CRM calls. PostgreSQL measured **1.062 s** from first queue insertion to the last durable mapping. The four successful request plans recorded **79–232 ms** each from request-plan start to outcome normalization.
- Migration runner verified prior checksums and applied through version **040**. The Phase 5B.3 SQL regression passed in its rollback transaction. Native tests exercised both new functions with real lease, retry and audit outcomes.
- The repository worker and regression parent matched their MCP-read instance versions on node definitions, credential references and connections. Worker settings matched as well. The exact repository JSON was imported. n8n-managed metadata is excluded from parity.
- Before and after, the 42 historical pending rows had identical ordered row digest `f49fd8d30c701933364f1216e0725afe`. The pre-existing succeeded row had digest `d90461f2b8b3c20cc70e28f122ff2ab0`. No historical queue entry was processed by the native worker.
- All test workflows and the CRM worker are inactive. No enabled schedule trigger was present in the published workflows inspected through MCP. The verification ran only synthetic inputs and internal CRM calls. Integration permissions and the published sales workflow were left as configured.

## Remaining limitations

- These tests exercise a controlled native caller. No production sales workflow calls the CRM worker automatically, and no recurring queue worker is enabled.
- A Lead records the Account's name under the current EspoCRM model. The API read verified that name; it did not assert a relational Lead-to-Account foreign key. [EspoCRM Lead entity definition](https://github.com/espocrm/espocrm/blob/master/application/Espo/Modules/Crm/Resources/metadata/entityDefs/Lead.json)
- Authentication, permission and edit-conflict fixtures remain in review. The lease-expiry fixture with no remote match remains retryable. Synthetic records were retained as evidence.
