# Phase 2.4 — Intelligent Business Routing

## Scope and safety boundary

Phase 2.4 extends the inactive NEXUS OPS email pipeline after successful local classification. It creates only internal PostgreSQL records. It does not send email, approve payments, delete messages, change external systems, call paid APIs, or connect to ATLAS.

The held-out Phase 2.3B benchmark is an explicit design input: `other` recall was 35% (F1 51.85%). Therefore every `other` classification is placed in human review. Model-reported confidence is kept separate from calibrated probability; this phase does not treat it as a probability or silently calibrate it.

## Workflow architecture

```text
NEXUS OPS | Email Intake (inactive)
  Manual Trigger + synthetic generator
    -> Normalize & Validate Email
    -> valid / invalid
       invalid -> rejection persistence -> rejected
       valid -> incoming email persistence
             -> classification claim
             -> NEXUS OPS | Email Classification
             -> classification result
                accepted + succeeded -> Business Router
                all other states -> explicit unrouted result

NEXUS OPS | Business Router (inactive)
  Receive Classified Email
    -> Evaluate Conservative Routing Policy
    -> claim_business_routing (row lock, one attempt per email)
    -> review gate OR native Switch(category)
       sales      -> sales_leads
       finance    -> finance_requests
       support    -> support_tickets
       operations -> operations_tasks
       spam       -> spam_quarantine (reversible)
       other      -> human_review_queue
       fallback   -> human_review_queue
    -> persist_business_action
    -> accepted / duplicate / review / database_failure
```

The parent integration is guarded by both `classification_status = succeeded` and `result = accepted`. Rejected, duplicate, pending, review, retryable-failure, database-failure, and incomplete classification outputs cannot reach a business action.

## n8n workflows

- `NEXUS OPS | Email Intake` — ID `I724WXSqjLtgj8KI`, updated with the accepted-only gate, subworkflow call, routed-result formatter, and explicit unrouted-result formatter.
- `NEXUS OPS | Email Classification` — ID `d985mCyNw8uhthna`, preserved from Phase 2.3B.
- `NEXUS OPS | Business Router` — ID `Hej2pv2UknkRax4L`, reusable router created in this phase.

All three workflows remain inactive and unpublished. The PostgreSQL credential is the existing manually-created `NEXUS OPS PostgreSQL`; no new credential or secret is stored in the repository. HTTP/Ollama remains private and no external integrations were added.

## Routing policy

The `Evaluate Conservative Routing Policy` Code node is deterministic and runs before the database claim:

- Only `classification_status = succeeded` is eligible.
- Category and priority must be in the Phase 2.3B enums.
- `confidence_type` must be `model_reported`; `calibrated_probability` must remain null.
- Model-reported confidence below `0.75` is review-only. This threshold is a conservative operational policy, not a calibrated accuracy claim.
- `other` always receives `OTHER_CATEGORY_REVIEW`.
- High-risk terms involving payment approval, transfers, bank accounts, refunds, credentials, secrets, deletion, legal threats, or account termination receive `HIGH_RISK_BUSINESS_REQUEST` review.
- Finance records are internal requests only. No finance request is approved automatically.
- Spam is quarantined with `is_reversible = true`.
- Unknown Switch values use the explicit human-review fallback.

Review records contain reason codes and descriptions, but audit events do not contain email bodies or full rationales.

## Database schema and reliability

Migration `003_nexus_ops_phase_2_4_business_routing.sql` is reproducible and idempotent through the existing migration runner. It extends processing-event checks and adds:

- `business_routing_attempts`: one unique incoming email and one unique classification result per routing attempt; status, bounded attempt number, action reference, failure fields, and timestamps.
- `sales_leads`: sender contact, inquiry summary, priority, and follow-up status.
- `finance_requests`: requester, request type, summary, priority, and review status.
- `support_tickets`: requester, issue summary, priority, and ticket status.
- `operations_tasks`: requester, task summary, priority, and completion status.
- `spam_quarantine`: sender, reason, reversible flag, quarantine status, and timestamps.
- `human_review_queue`: original category, priority, explicit reason code/description, and review status.

The application role has no direct table or sequence privileges. It can execute only the three new `SECURITY DEFINER` functions:

- `claim_business_routing(...)` locks the incoming email and classification result, returns `claimed`, `in_progress`, `duplicate`, or `review`, and allows bounded recovery after a retryable failure.
- `persist_business_action(...)` locks the routing attempt and uses unique routing-attempt constraints plus `ON CONFLICT DO NOTHING` to enforce one initial action.
- `record_business_routing_failure(...)` changes incomplete writes to `retryable_failure` and records a structured audit event.

The function search path is fixed to `nexus_ops, pg_catalog`. PostgreSQL remains private to the Compose network. Permission verification returned no application-role `SELECT` access to `nexus_ops.sales_leads` and no access to n8n's `public.workflow_entity`; execution of the approved business function is granted.

## Verified native tests

| Test | Native execution(s) | Observed result | Database verification |
|---|---:|---|---|
| Sales | Router 45 | `accepted`, `sales_lead` | One `sales_leads` row and `routing_succeeded` event |
| Finance | Router 46 | `accepted`, `finance_request` | One finance request |
| Support | Router 47 | `accepted`, `support_ticket` | One support ticket |
| Operations | Router 50 | `accepted`, `operations_task` | One operations task |
| Spam | Router 49 | `accepted`, `spam_quarantine` | One reversible quarantine row |
| Other | Router 48 | `review`, `human_review` | One review row; `OTHER_CATEGORY_REVIEW` |
| Duplicate replay | Router 51 | `duplicate`, action id retained | No second action row |
| Concurrent duplicate submissions | Routers 52 and 53 | one `accepted`, one `duplicate` | One support action for the shared email |
| High-risk finance | Router 56 | `review`, `human_review` | Review row; `HIGH_RISK_BUSINESS_REQUEST` |
| Invalid classification | Router 55 | `review`, `INVALID_CLASSIFICATION_STATUS` | No successful business action |
| Database failure | Router 58 | `database_failure` | `routing_retryable_failure` event recorded |
| Recovery after failure | Router 59 | `accepted`, `sales_lead` | Retry attempt 2 created the action |
| End-to-end parent pipeline | Parent 60; subworkflow 61/62 | validation → classification → `accepted` business route | Persisted email, classification, sales lead, and audit events |
| Phase 2.1 missing message ID regression | Parent 66 | `rejected`, `MISSING_MESSAGE_ID` | Rejection persisted; no routing |
| Phase 2.1 empty subject regression | Parent 63 | valid and `accepted` | Non-empty body remained valid and routed |

Service health after tests: n8n, PostgreSQL, and Ollama all reported healthy. No credentials or passwords were emitted in test output or committed files.

## Limitations

- The benchmark remains synthetic and does not establish production accuracy. The `other` review rule is deliberately conservative because its held-out recall is weak.
- Model-reported confidence is not calibrated probability. A future calibration phase is required before probabilistic automation.
- Human review UI/adjudication is represented by a durable queue only; no reviewer application is included.
- The risk detector is deterministic defense-in-depth, not a complete semantic risk classifier.
- The n8n canvas still reports a pre-existing collapsed-group ceiling warning after grouping; it has no execution impact, and the new stages are grouped where graph rules permit.
- Synthetic test rows are removed after verification; the native execution history remains in n8n for auditability.
