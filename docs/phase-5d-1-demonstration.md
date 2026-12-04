# Phase 5D.1 — Live demonstration guide

The rehearsal uses normalized synthetic envelopes through published n8n Email Intake. The Gmail poller, Telegram delivery, CRM recurrence and SLA recurrence stay inactive. Before the rehearsal, check that `nexus_ops.phase5d_orchestration_policy.live_enabled` is false.

Use `Receive Normalized Email` with `source=phase5d1-synthetic`, `has_attachments=false`, and a timezone-qualified `received_at` set to the rehearsal clock. Use each message ID once. Reusing it deliberately tests replay. For both first messages use an empty `reply_references` array and distinct provider thread IDs.

## Sales envelope

- Message ID `phase5d1-demo-sales-01`
- Sender `nora@rowanbridge-rehearsal.example.test`
- Subject **Request a quotation for Analytics Pro**

> My name is Nora Wells from Rowanbridge Research. Please quote Analytics Pro for 25 users, with dashboard export, SSO, and monthly reporting. Our budget is USD 18,000, and we need deployment within 45 days.

Expected extraction includes Nora Wells, Rowanbridge Research, the sender address, Analytics Pro, 25 users, dashboard export, SSO, monthly reporting, USD 18,000 and 45 days. Expect a qualified inquiry and one Account, Contact, Lead and follow-up Task for a fresh identity. The Contact links to the Account, the Lead carries the company name, and the Task links to the Lead. One `qualified_sales` Telegram outbox item carries the Lead reference once available. Its synthetic delivery state is terminal. The follow-up stays a human-reviewed draft.

## Critical support envelope

- Message ID `phase5d1-demo-support-01`
- Sender `portal.oncall@rowanbridge-rehearsal.example.test`
- Subject **Technical support: Customer Portal production outage**

> I need technical support. The Customer Portal production outage is ongoing. The Customer Portal is completely down. All users cannot sign in or place orders, and order processing has stopped. We request a first response within 15 minutes and resolution within four hours.

Expected extraction includes Customer Portal, a reported production outage, and broad user and order impact. The priority rule resolves to Critical. The demo SLA uses 15 elapsed minutes to first response and four elapsed hours to resolution, starting at receipt. Expect one Case with Urgent priority, New/open state, both deadline fields and `nexus-ops:support-ticket:<ticket_id>` as the Case key. Related Account and Contact fields use mapped IDs when available. A new unmatched sender does not cause the Case worker to create an Account or Contact. Expect one critical Telegram outbox record enriched with the Case reference, then at most one warning and breach for each eligible milestone if the clock is explicitly advanced in the scoped SLA test. All resulting synthetic notices stay non-dispatchable, and the customer response remains a draft.

## Activation and deactivation

1. Record the published Intake, Router and CRM dependency versions. Verify that the Telegram dispatcher draft uses `claim_phase5d_live_notification` and the two recurrence drafts use the live-only scope. Confirm the local CRM credential can read, create and edit its own records.
2. Rehearse both envelopes through the normalized intake callable. Confirm a fresh message ID, one durable subject per envelope, one mapping per CRM entity, and the expected outbox isolation. Human review remains the stop condition for an ambiguous envelope or a CRM conflict. Use the manual recovery entry with the exact subject ID for a retry.
3. For a separately authorized live session, an operator enables `live_enabled` in the NEXUS OPS database, verifies the approved Gmail mailbox and label, then publishes only the approved Gmail version. Publish the CRM and SLA schedules only if that session requires automatic recovery and monitoring. Keep Telegram delivery inactive until explicitly authorized for that session. Before enabling delivery, confirm the guarded dispatcher version and the intended live recipient policy.
4. To stop a live session, close `live_enabled` and unpublish Gmail Ingestion, Telegram delivery and both recurrence workflows. Check for in-flight executions and inspect the audit results before another rehearsal. The cutoff and provenance rules keep historical work and synthetic notifications excluded even after a later activation.
5. For workflow rollback, restore Email Intake to `e2c1adfe-1a1e-426a-999e-2f7437d4c513`, then Business Router to `7694034d-1f34-4c6b-a6e3-1f01e8bfe27f`. Those published snapshots are the Phase 5C.2 exports. Keep external producers inactive while restoring. The durable database records remain available for audit.
