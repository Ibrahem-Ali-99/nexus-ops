# Phase 5C.1 — Intelligent support processing and SLA management

Implementation resumed from `a2852079a76462452e4c2e01c0f176320e6d23c3`. The evidence below is from synthetic native n8n executions on November 30, 2026. Times in the evidence are UTC unless specified.

## Processing and persistence

Migrations 041–042 extend `support_tickets` and reuse `incoming_emails`, the Business Router's routing claim, `processing_events`, the existing contact email normalization and unique customer contact key, and organization membership from an existing contact. A new sender creates a contact by its persisted normalized sender address. Names, account references and service details in the email cannot change the customer identity or assign an organization. Existing legacy support tickets retain their fields and lifecycle.

The inactive normalized Email Intake verification workflow passes optional provider Message-ID, provider thread ID and reply reference arrays into the inactive verification router. The router retains its existing classification and force-review checks. Its accepted support branch invokes **NEXUS OPS | Support Ticket Processing**. PostgreSQL reads the original stored email for that routing claim. A reply requires an exact message reference in the same source, with the same normalized sender, and agreement with known thread IDs. Conflicting candidates, sender mismatches, unidentified reply references and a reused thread without an exact matching reference go to human review. An ordinary message without reply evidence starts a distinct issue. Subject similarity and extracted account references do not determine ticket association.

The worker sends a bounded request to local Qwen `qwen3:8b`. Its JSON format includes identity evidence, issue summary and category, affected service, urgency, business impact, order/account references and missing information. n8n validates the full schema, bounds fields and arrays, and retains text facts only when grounded in the stored email. Reported sender and message identifiers come from the input path. Suspected injection or malformed output goes to review. Transient inference failure and database failure use the routing attempt's existing retry state. Drafts use a fixed acknowledgement and an optional missing-information question. They stay in `review_required` and make no diagnosis, response-time promise or contractual commitment. Missing-information suggestions are advisory.

A ticket row and its first message, audit event, held CRM case handoff and response draft are written atomically. Replies append to the conversation and have their own draft and held case event. A database message key, routing row lock and sender/source lock prevent replay duplicates and serialize association decisions. Immutable support events retain review, lifecycle, warning and breach evidence. CRM case and Telegram escalation intents have a separate held status and no dispatcher.

## Deterministic priority and demonstration SLAs

Priority is calculated in PostgreSQL. The worker stores model extracts separately from normalized source evidence. Explicit reported production outage and broad impact can be retained from the surrounding literal wording even when the model quotes only part of the statement. Critical is mapped to the legacy `urgent` column value for compatibility.

| Support priority | Deterministic rule | First response | Resolution | Warning lead |
| --- | --- | ---: | ---: | ---: |
| Critical | Reported production or live-service outage and broad impact across users, customers or the business | 15 elapsed min | 240 elapsed min | 5 min |
| High | Explicitly blocked work, materially impaired access or operations, or explicit urgency with reported impact | 60 business min | 480 business min | 15 min |
| Normal | Default for reported issues with insufficient evidence for Critical or High | 240 business min | 960 business min | 60 min |
| Low | How-to question without reported impact or explicit urgency | 480 business min | 1440 business min | 60 min |

These are **demonstration policies**, seeded as `demo-5c1`. The configurable weekday and local-time window is Monday–Friday, 09:00–17:00 in `Africa/Cairo`. PostgreSQL applies the named timezone's seasonal offsets. The demo has no holiday calendar. Critical uses a continuous elapsed clock. Warnings use elapsed lead time before the stored deadline. Receipt starts the initial clock and is capped at actual time if the supplied receipt is in the future. Existing deadline timestamps survive policy changes. An operator can version policy rows and switch the active version in a transaction.

Start moves a ticket to in progress. Acknowledgement records a human-confirmed first response. Resolve and close end the current cycle. Reopen starts a fresh cycle with the then-enabled policy and preserves the previous deadlines in the event. A draft or customer reply does not acknowledge service or reopen a closed ticket. A warning or breach is unique per ticket, cycle and milestone. Late completion is evaluated even between scans, with the ending cycle evaluated before reopening. The SLA workflow operates on one explicit ticket. Its optional as-of timestamp is used for controlled verification.

## Native evidence

| Case | Native execution evidence | Persisted result |
| --- | --- | --- |
| New complaint and returning customer | Suite 1573, workers 1575 and 1577 | Tickets 12 and 13 shared Contact 42 and preserved distinct issues. Exact order references `SO-4412` and `SO-4413` were extracted. |
| Production outage, blocked workflow, routine question | 1579, 1581, 1583 | Ticket 14 Critical and availability, ticket 15 High, ticket 16 Low and how-to. |
| Existing reply and ambiguous association | 1585, 1587 | Reply appended to ticket 12. A two-ticket reference went to review without a ticket or draft. |
| Prompt injection and pre-existing organization | 1589, 1591 | Injection went to extraction review without a ticket or draft. Existing Contact 27 and Organization 6 were linked to ticket 17. |
| Replay and overlap | 1599, 1601–1603 | Replay returned duplicate. Native calls 1602 and 1603 began 21 ms apart and overlapped for 118 ms. One accepted ticket 19 and the other reported routing pending. PostgreSQL showed one conversation message and one draft. |
| Real database error and recovery | 1592 / 1594, 1596 / 1598 | A 501-character synthetic thread ID caused PostgreSQL to reject persistence. Routing attempt 103 recorded retryable failure in processing event 439. The same email and classification retried with valid metadata and succeeded on attempt 2 as ticket 18. |
| First-response and resolution SLA | 1608, 1610, 1612, 1614, 1616 | Ticket 14 produced first-response warning 22 and breach 26, resolution warning 29 and breach 32. Replaying the first warning returned zero events. |
| Start, acknowledgement, resolution, closure and reopen | 1607, 1609, 1611, 1613, 1615, 1617 | Ticket 16 followed the selected transitions. Reopen created cycle 2 and event 30. Replaying reopen returned the same event and cycle. |
| Normalized intake to ticket and reply | 1618 / 1621, 1622 / 1625 | Native classification and routing created ticket 20, then the normalized metadata linked the reply to that same ticket. |
| Explicit account reference through normalized intake | 1626 / 1629 | Ticket 22 captured exact evidence `ACCT-9042` without changing the sender's contact or organization. |

The first suite assigned the outage High because Qwen omitted “production” from its quoted urgency. Grounding the full literal outage context corrected the classification on the rerun while preserving the shorter model quote. Replay testing also exposed that the fixture setup needed to reuse the classification result returned by the existing claim function.

All six new tickets in run 1573 had the expected priority. The seven accepted support messages matched their reviewed category and sender expectations, and the two explicit order references and supplemental account reference matched exactly. These measurements describe the synthetic fixture set. Suite 1573 processed nine sequential cases in **14.633 s**. Qwen extraction plus validation was **1.116–1.823 s**, with a **1.532 s** median. The full normalized intake tests measured **9.119 s** for the first issue and **8.524 s** for its reply.

Deadline checks confirmed the Friday 13:30 UTC fixture's Critical response and resolution at 13:45 and 17:30 that day. The Normal deadlines crossed the weekend to Monday 09:30 and Tuesday 13:30. The Low ticket's original Monday 13:30 and Wednesday 13:30 deadlines stayed in event 30 after reopening. The SQL regression also checked a seasonal timezone offset and late completion.

## Verification and rollout

- The SQL regression explicitly called all six new database business functions and rolled back its fixture. It asserted deadline math, all priorities, replay, late breach, immutable audit, and held intents. The migration runner passed fresh initialization, repeat execution, legacy upgrade, and preservation through version 042.
- The application role can execute the four public workflow-facing business functions. It has zero direct access to the five new support tables and zero execute grants on the two internal rule helpers.
- All six committed exports match their inactive instance definitions. MCP read-back confirmed the support, SLA and fixture workflows. For the verification router and intake, MCP's details endpoint returned a `flatMap` error. Native CLI read-back confirmed the full matching node definitions, connections and settings for both.
- All six infrastructure services were healthy. The 42 historical pending CRM rows retained checksum `f49fd8d30c701933364f1216e0725afe` and the pre-existing succeeded row retained checksum `d90461f2b8b3c20cc70e28f122ff2ab0`. Support handoffs remained held. Verification used internal Qwen and PostgreSQL with synthetic messages; scheduled workflows stayed inactive.
- Automatic approval review rejected edits to the active Business Router and Email Intake because they could change handling of live messages. Both active workflows retained their original draft and published version IDs. The verified inactive copies are safe to re-import by their own IDs. Production rollout requires explicit approval, and provider adapters must supply trusted reference metadata for reply association.
