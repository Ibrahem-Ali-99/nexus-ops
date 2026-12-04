<!-- Public-release sanitized copy. Personal mailbox identifiers replaced with example.com placeholders. Original retained under docs/. -->

# NEXUS OPS Phase 5 completion

Closed December 1, 2026, from baseline `a9e41204468a8d53023053db42cf4887cd42bd1f`. The two authorized live emails produced one qualified sales inquiry and one Critical support ticket linked to the same customer. Authenticated EspoCRM reads confirmed their records and relationships. Telegram delivered one notice per demonstration. The live gate and all external and scheduled workflows are now inactive.

## What Phase 5 delivered

| Phase | Delivered and verified |
| --- | --- |
| 5A · Sales intelligence | Local Qwen extracts bounded sales facts from untrusted email. Deterministic qualification, normalized contact and organization identity, replay protection, internal follow-up tasks and immutable audit evidence are durable. Missing or ambiguous facts and prompt injection can go to review. [Sales evidence](phase-5a-intelligent-sales-lead-management.md) |
| 5B · EspoCRM synchronization | A restricted integration user writes scoped Account, Contact, Lead and Task projections. Queue leases, retries, correlation lookups and durable mappings protect concurrent and repeated work. Native tests covered partial recovery, actual timeouts and an outage, 401/403 responses, and manual edits. An uncertain POST is reconciled by authenticated read before another create is considered. [CRM evidence](phase-5b-3-crm-synchronization.md) |
| 5C · Support and SLA | Reused customer identity and stored provider references drive ticket creation and reply association. Source-grounded priority, durable conversation history, review-only drafts, lifecycle transitions and idempotent warnings and breaches are implemented. Critical uses 15 elapsed minutes for first response and four hours for resolution. Other demonstration priorities use configurable Cairo business hours. [Support and SLA evidence](phase-5c-1-support-sla.md) |
| 5C.2 · Case and escalation | The Case worker reuses the CRM queue, lease, attempt and conflict infrastructure. It maps supported customer relationships, exact external key, priority, lifecycle and UTC deadlines, preserving manually maintained fields. The Telegram outbox stores critical and SLA alerts with deduplication. Native synthetic tests verified reply updates, closure and reopening, uncertain creation and edit conflicts. [Case evidence](phase-5c-2-case-synchronization.md) · [Escalation rollout](phase-5c-2-support-rollout.md) |
| 5D · Live orchestration | Published Intake and Router call the appropriate business worker before scoped CRM synchronization. Attachment-first routing is preserved. Live enrollment and Telegram dispatch verify persisted provenance and cutoffs. Native synthetic orchestration, deliberate outage recovery, live sales recovery and uninterrupted live support were verified. [Orchestration evidence](phase-5d-1-orchestration.md) · [Synthetic rehearsal](phase-5d-2-rehearsal.md) · [Live sales recovery](phase-5d-4-gmail-routing-and-sales-recovery.md) |

## Uninterrupted live support demonstration

All timestamps below are on December 1, 2026 in Africa/Cairo unless marked UTC. Gmail received message `1a231902bb42a6aa` at **14:24:11** in a new provider thread with the same ID. Native execution 1965 confirmed sender `operator-mailbox@example.com`, the approved support subject and exact test-label ID `Label_8285720738234938675`. Retrieval 1966 confirmed that label against Gmail and found inline plain-text and HTML body parts with zero attachments. It wrote skip events 240–241. The parent emitted one attachment-free routing decision and invoked Email Intake once.

| Native stage | Execution | Started | Wall time |
| --- | ---: | --- | ---: |
| Gmail trigger and parent | 1965 | 14:25:32.168 | 10,962 ms |
| Selective Gmail Attachment Retrieval | 1966 | 14:25:32.196 | 578 ms |
| Email Intake | 1967 | 14:25:32.797 | 10,317 ms |
| Email Classification | 1968 | 14:25:32.841 | 4,786 ms |
| Business Router | 1969 | 14:25:37.667 | 5,430 ms |
| Support Ticket Processing | 1970 | 14:25:37.710 | 4,954 ms |
| Persisted CRM Orchestration | 1972 | 14:25:42.691 | 388 ms |
| Support Case Synchronization | 1973 | 14:25:42.836 | 219 ms |
| Telegram Notification Dispatch | 1974 | 14:26:09.453 | 340 ms |

Wall times nest under their parents. The Gmail metadata call took 523 ms, classification inference 4,753 ms, support extraction and validation 4,903 ms, the recorded CRM request plan 124 ms, and the Telegram send node 310 ms.

- **Persistence.** Incoming email 211 was accepted at 14:25:32.822. Classification 153 identified support and reported High priority at the classification stage. Support processing assigned the grounded category `availability` and deterministic `critical` priority for the Customer Portal outage. Exactly one open ticket, 42, and one `new_issue` conversation entry were created. Draft 43 remains `review_required`, and the worker returned `response_sent=false`. Intake and routing events are 631–634. Immutable support event 184 has key `support:message:211`. The live target finished revision 184.
- **Existing customer.** Ticket 42 reused Contact 81 (Mira Calder) and organization 21 (Silverfen Systems). EspoCRM Case `6b0ebcc6f0e3b7cb3` is native status `New`, Nexus state `open`, priority `Urgent`, and links to Account `6b0eb42a3c330ad5c` and Contact `6b0eb42a5d32ea94d`. The Case also lists that Contact in `contactsIds`. Its unique integration key is `nexus-ops:support-ticket:42`. Queue row 498, attempt 79 and mapping 62 record first-attempt success. Native Case lookup, POST and detail read each returned HTTP 200. The initial lookup found no matching Case.
- **SLA.** The receipt time started the elapsed `demo-5c1` clock. First response is due at **14:39:11** and resolution at **18:24:11**, exactly 900 and 14,400 seconds later. The Case persisted the matching UTC values `12:39:11` and `16:24:11`. The ticket remained open and unacknowledged at verification.
- **Telegram.** Exactly one critical notification, outbox 133, was created at 14:25:42.641 and claimed at 14:26:09.469. Delivery execution 1974 claimed one row, validated against the authorized recipient. The Telegram API returned `ok: true`, provider message ID `15`, and text containing the Case reference. PostgreSQL marked it sent at **14:26:09.792**, with one attempt. The operator confirmed receipt.
- **Independent read-back.** Execution 1983 made five authenticated CRM detail reads and five exact correlation searches in 77 ms. All ten returned HTTP 200. Each correlation search returned exactly one integration-owned record. The read-back verified the Case fields and relationships and the four existing sales records.

## Live sales recovery and performance

Sales message `1a2315d45fdf3e6d` arrived at **13:28:34**. Original Gmail run 1838 failed at the paired-item lookup after child 1839 returned two skipped MIME parts. After the fix, exact-message recovery 1923 processed the saved input without resending it. It took **5.274 s** from manual start at 13:48:53.439 to completion. Published Intake 1925 took **4.019 s**, Sales Lead Processing 1928 took **2.180 s**, and CRM Orchestration 1929 took **605 ms** for four CRM worker executions 1930–1933.

Inquiry 50 (email 210, lead 67, follow-up task 38) qualified Mira Calder from Silverfen Systems for Analytics Pro, with 25 users, USD 18,000 and a 45-day timeline. CRM mappings 58–61 remain active and their queues succeeded on the first attempt. The Account and Contact IDs appear above. The Lead is `6b0eb42a7cb9b948e` and the Task is `6b0eb42a9a5d0c0d7`. The Contact links to the Account, the Lead carries the company name, and the Task links to the Lead. Dispatch 1935 delivered outbox 132 on the first attempt at **13:51:02.247**, with Telegram message ID 14 and the Lead reference.

| Measurement | Observed |
| --- | ---: |
| Live support recorded receipt → Gmail trigger | 81.168 s |
| Live support recorded receipt → durable Case mapping | 92.041 s |
| Live support recorded receipt → Telegram delivery | **118.792 s** |
| Live support Gmail trigger → Telegram delivery | 37.624 s |
| Live support notification creation → dispatch claim | 26.828 s |
| Live sales successful manual recovery workflow only | **5.274 s** |
| Live sales recorded receipt → Telegram delivery, including failure and operator recovery | **22 min 28.247 s** |

The uninterrupted support figure includes Gmail polling and the dispatcher wait. The sales recovery duration starts after diagnosis, correction and regression testing. The sales receipt-to-delivery interval also includes the failure and separate authorization checks before dispatch. Each live figure is one measurement. Earlier synthetic evidence includes 1.618–1.914 s for Phase 5A extraction, 7.666 s for the first Phase 5B sales-plus-CRM submission, 1.532 s median extraction plus validation in the Phase 5C.1 support fixture, and 89 ms median for nine successful Phase 5C.2 Case attempts on the queue timing metric.

## Resolved defects and remaining limits

- Scoped CRM recovery fixed field-ownership and SQL ambiguities and handled provider duplicate checks, stale versions, and responses lost after a create. Authentication, authorization and real field conflicts still require review. CRM verification was under the integration user's Own scope. The sales Lead stores the company name under the installed API. Ticket conversation history and response drafts remain local.
- Support grounding now retains explicit outage and broad impact from the source. Reply association uses provider references and sends ambiguous matches to review. The SLA policies are demonstration values with no holiday calendar. Warnings, breaches, lifecycle transitions and reopening were verified with scoped synthetic data. The live support run exercised ticket creation, deadline persistence and critical delivery while recurring SLA monitoring remained inactive.
- Gmail correlation now groups all MIME results per original message and carries the identifiers through invoice approval. Native regression 1885 passed an eight-input batch with seven distinct messages, and 1918 confirmed replay. Migration 046 fixed the reserved-domain eligibility predicate without rewriting outbox history. [Routing and migration evidence](phase-5d-4-gmail-routing-and-sales-recovery.md)
- Routine live intake, automatic retry and SLA schedules, and Telegram polling are outside the closed demonstration state. Historical queue work and synthetic review fixtures were preserved. The live runs provide observed timings for the two specific messages.

## Phase 5 closure and preservation

- Closed the live gate at **14:30:09.643**, then unpublished Gmail Ingestion and Telegram Notification Dispatch. Telegram Update Polling, Support SLA Monitoring and Controlled CRM Background Recovery remain inactive. Fourteen manual or callable workflows remain published, with zero external triggers. The two demonstration messages were left intact and were never replayed during closure.
- The approved identity has one contact and one organization, one inquiry, one sales lead, one follow-up task, one support ticket, one conversation entry and one draft. CRM correlation reads returned one of each mapped entity. Two live outbox rows are sent, each once. All 12 synthetic-provenance notices remain terminal and all 21 pending notices lacking live provenance remain ineligible. There are zero unexpected dispatch candidates or unresolved CRM, outbox or Telegram polling leases. Telegram polling offset is `253786975`.
- Email and CRM cutoffs remain **163** and **334**. All 42 historical pending CRM rows retain checksum `f49fd8d30c701933364f1216e0725afe`. The historical succeeded row retains `d90461f2b8b3c20cc70e28f122ff2ab0`. The live sale and support traces contain no payment or customer-reply actions, and no scoped approval request exists for either. The only live sends during the demonstration window were the two authorized Telegram notices.
- All six infrastructure services reported healthy. Installed migration filenames and checksums match all 46 repository migrations. Repository/native parity passed for the active callable and closed external workflow graphs, connections, credential references and settings. Historical classifier, sales CRM and Case exports retain their original publication metadata. Telegram polling and approval parity account for n8n-generated node IDs and the installed polling node's `CUSTOM.` type prefix. The dependency versions and native publication states were verified independently. The local Gmail routing regression passed all three tests without replaying live messages.
