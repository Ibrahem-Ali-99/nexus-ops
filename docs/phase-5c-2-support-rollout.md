# Phase 5C.2 — Controlled support rollout and EspoCRM Case boundary

Resume point `efd0461de9e2603aa9fb1d35094023eacde6e597`. Native executions took place on November 30, 2026. This report covers the verified support rollout and SLA outbox work and the original Case access boundary. The later administrator configuration and successful CRM verification are recorded separately. [Case synchronization evidence](phase-5c-2-case-synchronization.md)

## Published rollout and rollback

The authorized draft changes matched the verified Phase 5C.1 graphs. The Business Router gained the optional provider message reference, thread ID and reply reference inputs plus the support child and its result formatter. The support route now calls that child. Email Intake gained the same optional inputs and forwards them to the production Router. Existing trigger settings, non-support branches and canvas layout were preserved.

| Publication order | Workflow ID | Published version | Previous active version |
| --- | --- | --- | --- |
| 1. Support Ticket Processing | `NxOpsPh5C1Support` | `698ed8bf-1d27-4d10-849e-631016870d70` | Inactive |
| 2. Business Router | `Hej2pv2UknkRax4L` | `7694034d-1f34-4c6b-a6e3-1f01e8bfe27f` | `00336d5a-0fc1-4b38-91df-15246ed1a9a0` |
| 3. Email Intake | `I724WXSqjLtgj8KI` | `e2c1adfe-1a1e-426a-999e-2f7437d4c513` | `1f0fad09-0305-47dc-8d38-d356864a4ae1` |

The pre-rollout published versions were exported by exact version ID before the draft edits. Backup files are in `workflows/backups/phase-5c-2`. The repository exports match the native published nodes, connections and settings. An approved rollback would republish the pinned Email Intake version first, then the pinned Router version, and return the support child to inactive if preserving its prior state. Workflow rollback preserves the support events and database schema.

The 11 published workflows had only manual or callable triggers. Gmail Ingestion, Telegram Update Polling, Telegram Notification Dispatch, and Support SLA Monitoring were confirmed inactive. The rollout used native n8n draft edits and dependency-ordered publication.

## SLA escalation and native evidence

Migration 043 routes support audit events into the existing transactional Telegram outbox and reuses its configured private-chat recipient policy and idempotency constraint. Critical intake and each warning or breach use their immutable event replay key. Outbox payloads contain the ticket number, priority and milestone without customer email text. Resolved and closed tickets are skipped, and their unclaimed pending or failed notices are retired. Late historical SLA breaches can still be recorded internally. The existing lifecycle and human-review draft behavior remains in effect.

The inactive monitor is configured for a five-minute cadence in Africa/Cairo, with at most 25 tickets per scheduled evaluation. The manual entry requires a single explicit ticket ID. Row locks and unique replay keys make concurrent monitoring and replay safe. Synthetic addresses ending in `.test` create terminal outbox evidence with `SUPPORT_SYNTHETIC_DELIVERY_SUPPRESSED`, so those notices stay non-dispatchable if the Telegram dispatcher is enabled later.

| Synthetic check | Native executions | Persisted result |
| --- | --- | --- |
| Published intake and Router contact path | Intake 1631, Router 1633, support 1634 | Critical ticket 23, Contact 53, draft 21 and critical outbox record 71. |
| Existing ticket reply | Intake 1635, Router 1637, support 1638 | Reply appended to ticket 23 with draft 22. |
| Returning customer | Intake 1640, Router 1643, support 1644 | Ticket 24 linked existing Contact 27 and Organization 6. |
| First-response warning and replay | 1639, 1642 | Outbox record 72 for the first warning, then zero new events on replay. |
| First-response breach and resolution warning/breach | 1645–1647 | Outbox records 73–75, one per milestone and severity. |
| Closure and reopen replay | 1648, 1655–1658 | Resolve event 62 and close event 65. Closed scan returned zero events. Reopen and replay both returned event 69 and SLA cycle 2. |
| Concurrent duplicates | Coordinator 1649, children 1650 and 1651 | Children started 16 ms apart. One accepted ticket 25, and the other returned routing pending. PostgreSQL showed one message and one draft. |

For ticket 23, PostgreSQL confirmed two messages, two drafts, and five synthetic notification rows with status `dead`, attempt count zero, and no sent timestamp. The historic CRM queue still contains 42 pending rows with the identical ordered digest `f49fd8d30c701933364f1216e0725afe`. The earlier succeeded row also retained its digest `d90461f2b8b3c20cc70e28f122ff2ab0`.

The Phase 5C.2 rollback SQL regression explicitly called `enqueue_support_event_notification` and `monitor_support_sla`. Inserting and transitioning the synthetic ticket invoked the new PostgreSQL trigger. Tests covered replay, closure retiring a pending notice, and a new SLA-cycle event after reopen. The Phase 5C.1 SQL regression also passed with migration 043 installed. The migration runner passed fresh initialization, repeat execution, legacy upgrade and data preservation through version 043. Native read-back confirmed that the inactive monitor and Case ACL probe match their repository exports.

## EspoCRM Case access before administrator configuration

Native read-only probe execution **1630** used the existing encrypted integration credential. `GET /api/v1/App/user` returned HTTP 200. A marker-scoped `GET /api/v1/Case` returned **HTTP 403**, with `X-Status-Reason: No read access.` The identity response contained no Case grant at the inspected ACL path. The installed entity definitions confirm standard Case status, priority and Account and Contact links. Their write behavior still requires authenticated verification.

An EspoCRM administrator must update the role assigned to `nexus_ops_api` under **Administration → Roles → Cases**.

| Setting | Required value |
| --- | --- |
| Cases access | Enabled |
| Create | Yes |
| Read | Own |
| Edit | Own |
| Delete | No |
| Stream | No |

For Own access, test Cases must be assigned to the API user. If the role uses field-level restrictions, permit read/write for Case name, status, priority, description or the integration correlation field, self-assignment, and the Case Account and primary Contact links. Keep Account and Contact permissions at their existing levels and link only already visible mapped records. Leave unrelated scopes and fields untouched.

The installed Case priorities are Low, Normal, High and Urgent. The built-in lifecycle is New, Assigned, Pending, Closed, Rejected and Duplicate. It supplies neither support deadline field and combines resolved and closed in the built-in mapping. To represent the requested deadlines and distinguish the local lifecycle values, create these integration-managed fields in **Administration → Entity Manager → Case → Fields**, with read/write between the integration role and its own Cases.

| Field | Type | Values or use |
| --- | --- | --- |
| `cNexusFirstResponseDueAt` | Date-Time | First-response deadline |
| `cNexusResolutionDueAt` | Date-Time | Resolution deadline |
| `cNexusSupportState` | Enum | `open`, `in_progress`, `resolved`, `closed` |

Confirm the resulting REST field names with the administrator. A dedicated varchar correlation field `cNexusSupportKey` is required if Case descriptions are maintained manually. It should store `nexus-ops:support-ticket:<ticket_id>` and support exact lookup. The PostgreSQL conversation log remains authoritative, and CRM protection requires comparing integration-owned fields against their last applied values before an update.

The verification stopped CRM work at the access boundary. Case creation, update, relationship read-back, retries, and manual-edit conflicts remain unverified. The held CRM Case intents remain separate from the historical CRM work, and no API role or Case field was changed.
