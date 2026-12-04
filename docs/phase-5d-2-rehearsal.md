# Phase 5D.2 controlled synthetic rehearsal

December 1, 2026. Baseline `02989a12d88624b36ffc5f9c9c5a989f90bfcc08`. Both prepared envelopes from the [Phase 5D.1 demonstration guide](phase-5d-1-demonstration.md) passed through the native, published Email Intake callable. The inactive synthetic caller workflow was run manually in n8n once per envelope. Only its envelope source node received pinned data. Its Execute Sub-workflow node waited for the real Intake execution, and the production workflow definitions were left untouched.

## Native executions and latency

Durations are n8n execution wall time in milliseconds. The Router includes the business processor and CRM orchestration, and Intake includes classification and the Router. The durations should not be added together.

| Stage | Sales execution / ms | Support execution / ms |
| --- | --- | --- |
| Synthetic caller | 1807 / 12,778 | 1817 / 6,720 |
| Published Email Intake | 1808 / 12,713 | 1818 / 6,685 |
| Email Classification | 1809 / 8,875 | 1819 / 1,061 |
| Business Router | 1810 / 3,594 | 1820 / 5,502 |
| Sales Lead Processing or Support Ticket Processing | 1811 / 2,447 | 1821 / 5,214 |
| Persisted CRM Orchestration | 1812 / 958 | 1822 / 208 |
| CRM worker | 1813 / 255, 1814 / 135, 1815 / 122, 1816 / 143 | 1823 / 126 |

All executions succeeded. Persisted classification inference took 8,828 ms for sales and 1,031 ms for support. The extraction stages reported 2,378 ms and 5,152 ms respectively. Native EspoCRM read-back execution 1824 took 54 ms.

## Business records and audit

- **Sales envelope `phase5d1-demo-sales-01`.** Incoming email 191 and classification 146 recorded sales. Extraction identified Nora Wells, Rowanbridge Research, Analytics Pro, 25 users, dashboard export, SSO, monthly reporting, an explicit USD 18,000 budget, and a 45-day timeline. Inquiry 49 and lead 66 were qualified. Contact 78 linked to organization 20. Follow-up task 37 is open. Intake and routing events are 590–593. Sales audit 202 recorded `sales:lead:66:qualification:qualified`; audit 203 recorded `sales:inquiry:49:processed`.
- **Support envelope `phase5d1-demo-support-01`.** Incoming email 192 and classification 147 recorded support. The support processor normalized the model's product category to **availability**, then assigned **Critical** priority based on the ongoing Customer Portal outage, loss of access for all users, and halted orders. Ticket 40 is open with one conversation item in thread `phase5d1-demo-support-thread-01` and local contact 79. Draft 41 is `review_required`. Intake and routing events are 594–597. Support event 181 recorded `support:message:192` and the CRM Case handoff.
- **SLA.** The persisted receipt was 2026-12-01 11:17:04.933 UTC. First response was due at 11:32:04.933 UTC and resolution at 15:17:04.933 UTC, exactly 900 and 14,400 elapsed seconds later. EspoCRM stored 11:32:04 and 15:17:04 UTC at second precision. The installed `demo-5c1` policy uses `Africa/Cairo`; these deadlines are demonstration values.
- **Uniqueness.** Each message produced one accepted incoming email and one business routing attempt. The sales fixture produced one inquiry, one lead, and one follow-up task. The support fixture produced one ticket, one conversation message, and one draft. The synthetic CRM targets reached finished revisions 203 and 181. This rehearsal used one submission per envelope.

## Authenticated EspoCRM evidence

Execution 1824 used the existing encrypted integration credential. The five detail reads and five correlation searches all returned HTTP 200. Each search returned one owned record and its ID matched the active database mapping. Each of the five scoped queue rows succeeded in one attempt.

| Entity | EspoCRM ID | Correlation | Mapping / queue / attempt |
| --- | --- | --- | --- |
| Account | `6b0eaca7c519e3976` | `nexus-ops:organization:20` | 52 / 453 / 69 |
| Contact | `6b0eaca7eeb427b75` | `nexus-ops:contact:78` | 53 / 450 / 70 |
| Lead | `6b0eaca81f655869e` | `nexus-ops:sales-lead:66` | 54 / 452 / 71 |
| Task | `6b0eaca84494f2929` | `nexus-ops:follow-up-task:37` | 55 / 457 / 72 |
| Case | `6b0eacbcf00704927` | `nexus-ops:support-ticket:40` | 56 / 473 / 73 |

The Contact's `accountId` matched the Rowanbridge Research Account, the Lead held `accountName=Rowanbridge Research`, and the Task's `parentType=Lead` and `parentId` matched the Lead. The Case read back as `Urgent`, native status `New`, support state `open`, with both SLA fields and the exact `cNexusSupportKey`. Its Account and Contact links were empty because this requester had no mapped CRM relationship.

## Outbox and safety

- Sales notice 117 (`qualified_sales`, provenance `phase5d-sales:49`) carried Lead `6b0eaca81f655869e`. Support notice 118 (`support_critical`, provenance `support-event:181`) carried Case `6b0eacbcf00704927`. Each recorded `dead`, zero attempts, no provider message ID, synthetic provenance, and false dispatch eligibility. There were no existing live-provenance notices awaiting dispatch.
- The live gate stayed closed and cutoffs stayed at email 163 and CRM queue 334. The 42 historical pending rows retained checksum `f49fd8d30c701933364f1216e0725afe`. The historical succeeded row retained checksum `d90461f2b8b3c20cc70e28f122ff2ab0`. There were zero unresolved CRM, notification outbox, or Telegram polling leases.
- Gmail Ingestion, Telegram Notification Dispatch, Telegram Update Polling, Controlled CRM Background Recovery, and Support SLA Monitoring stayed inactive. No Gmail messages were retrieved, Telegram notifications delivered, or customer replies sent. Executions 1776 and 1777 were neither resumed nor modified.

## Operator procedure for a separately approved live demonstration

Use two operator-controlled, deliverable sender addresses and verify the actual normalized Gmail `From` address for each. Check those addresses against existing NEXUS OPS mappings and the integration-owned CRM scope. A matching identity may reuse records or require review. Use the separately approved display identity in the sales body below. The rehearsal has already created Nora Wells and Rowanbridge Research, and reusing that contact name with a different address can trigger an EspoCRM duplicate check. PostgreSQL and native CRM execution 1825 found zero matches for the proposed live names Mira Calder and Silverfen Systems. The exact live sender addresses still need collision checks. Send the examples below as two new messages in separate Gmail threads, without attachments. Gmail supplies the live message and thread identifiers. Confirm the test mailbox's `NEXUS_OPS_TEST` label contains only approved messages for the session.

### Sales email

**Subject** `Request a quotation for Analytics Pro`

> My name is Mira Calder from Silverfen Systems. Please quote Analytics Pro for 25 users, with dashboard export, SSO, and monthly reporting. Our budget is USD 18,000, and we need deployment within 45 days.

Expect a qualified inquiry for 25 users, USD 18,000 and 45 days, an Account/Contact association, a Lead and its follow-up Task, and one qualified-sales outbox item with the Lead reference. Check the real sender's identity before promising fresh Account and Contact creation. If the name and company in the body conflict with an existing CRM identity, stop for review.

### Support email

**Subject** `Technical support: Customer Portal production outage`

> I need technical support. The Customer Portal production outage is ongoing. The Customer Portal is completely down. All users cannot sign in or place orders, and order processing has stopped. We request a first response within 15 minutes and resolution within four hours.

Expect an open availability ticket at Critical priority, one conversation entry, a review-only draft, one Urgent Case with the ticket key, and one critical outbox item with the Case reference. The demonstration deadlines are actual receipt plus 15 elapsed minutes and four elapsed hours. A later SLA warning or breach depends on the separately approved monitor and the ticket still being eligible.

### Activation order

1. Verify the published callable chain. Keep Email Intake, Email Classification, Business Router, Sales Lead Processing, Support Ticket Processing, Persisted CRM Orchestration, CRM Synchronization, and Support Case Synchronization published. Keep the Gmail attachment dependencies published as well: Gmail Selective Attachment Retrieval, Gmail Attachment Intake, Invoice Processing, Invoice Reconciliation, and Invoice Approval Integration.
2. Confirm the two operator-controlled senders and the exact label ID `Label_8285720738234938675`. Recheck the closed gate, historical checksum, outbox eligibility, and leases. Obtain explicit approval for the live window before an operator sets `nexus_ops.phase5d_orchestration_policy.live_enabled=true`, preserving both cutoffs.
3. Publish only the approved Gmail Ingestion draft `e3300587-c97d-4273-b895-3145ccc826e4` to begin intake. During the window, have the operator submit and label the approved messages, then trace their native outputs and database/CRM records. Enable Controlled CRM Background Recovery `d63f674c-c524-43a2-a6d6-1d12770c4095` or Support SLA Monitoring `e3f438ff-8da8-46fd-928e-b8fab618918b` only if automatic retries or SLA monitoring are in scope.
4. Keep Telegram Update Polling inactive. Enable Telegram Notification Dispatch `ea91148e-b334-4060-83ac-cfeebe4ff6d8` only after separate delivery authorization, verification of the private recipient, and a review of the eligible outbox rows. Keep customer replies subject to human review.
5. End the window by closing the live gate first, then unpublish Gmail Ingestion and any schedules or dispatcher enabled for the session. Check executions, leases, audit rows, and the historical checksum. Stop for ambiguous identity or CRM conflicts. Use scoped recovery by the exact subject ID for an eligible CRM retry.
