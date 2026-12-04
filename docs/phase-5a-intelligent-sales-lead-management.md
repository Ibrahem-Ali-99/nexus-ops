# Phase 5A — Intelligent Sales Lead Management

Status: implemented and synthetically verified on 2026-11-29. No Gmail, Telegram, outbound email, CRM, payment, or other external action was enabled.

## Architecture

Phase 5A extends the existing sales_leads and Business Router records. Migration 033 adds:

- normalized customer organizations and contacts;
- sales_lead_inquiries for many inquiries per contact;
- sales_interactions and sales_follow_up_tasks;
- immutable sales_audit_events;
- provider-independent sales_crm_sync_queue;
- lead contact/inquiry links, qualification and lifecycle fields;
- normalize_sales_contact_email, qualify_sales_lead, and persist_sales_lead_processing.

Migrations 034 and 035 are corrective, reproducible follow-ons. 034 makes company, name, budget and timeline optional for qualification. 035 fixes the PL/pgSQL ambiguity in ON CONFLICT by using the named follow-up-task uniqueness constraint. Migration 035 is applied; migration 033 was not modified.

The app role receives only the required table/sequence/function privileges. Business writes occur through SECURITY DEFINER functions; direct application-table insertion remains denied.

## Workflow

Native workflow: NEXUS OPS | Sales Lead Processing

- n8n workflow ID: wLLm0dai2wxod7tN
- published version: 499e7d24-1b79-4f70-9d50-b692aae88d73
- seven nodes: subworkflow trigger, bounded/untrusted-input preparation, local Qwen HTTP request, independent validation, PostgreSQL persistence, stable outcome envelope, safety note;
- local model endpoint: Ollama qwen3:8b; no cloud inference;
- strict JSON Schema output with explicit null for absent facts;
- bounded body size, prompt-injection detection/sanitization, HTTP retry limit, independent type/range/nullability checks;
- deterministic qualification is separate from extraction:
  - qualified when product interest and customer requirements are present, with valid contact identity;
  - review for missing core facts, low confidence, prompt-injection indicators, invalid model output, or database failure;
  - optional company name, personal name, budget, currency and timeline do not alone force review;
- follow-up drafts are persisted as internal suggestions only and are never sent.

The existing Business Router (Hej2pv2UknkRax4L) now branches accepted sales routes to this subworkflow and retains its existing routing outcome. Its latest published version is 00336d5a-0fc1-4b38-91df-15246ed1a9a0.

Reproducible workflow sources and native exports:

- [Sales lead workflow source](../workflows/nexus-ops-sales-lead-processing-phase-5a.ts)
- [Sales lead native export](../workflows/nexus-ops-sales-lead-processing-phase-5a.export.json)
- [Business Router native export](../workflows/nexus-ops-business-router-phase-5a.export.json)
- [Native regression parent](../workflows/nexus-ops-phase-5a-sales-lead-native-regression.ts)

## Native execution evidence

Manual parent execution 1469 ran from 2026-11-29T19:46:19.969Z to 2026-11-29T19:46:30.679Z and completed successfully. It invoked the real n8n parent-to-subworkflow path six times; child executions were 1470–1475. The Qwen HTTP node ran in each child; no isolated JavaScript-only substitute was used.

Persisted identifiers for the fresh -v5 fixtures were:

| Case | Lead | Inquiry | Contact | Qualification | Extraction | Latency |
|---|---:|---:|---:|---|---|---:|
| new inquiry | 40 | 26 | 12 | qualified | valid | 1,662 ms |
| returning inquiry 1 | 41 | 27 | 13 | qualified | valid | 1,705 ms |
| returning inquiry 2 / high priority | 42 | 28 | 13 | qualified | valid | 1,914 ms |
| missing contact/content | 43 | 29 | — | review | review | 1,618 ms |
| ambiguous inquiry | 44 | 30 | 15 | review | review | 1,689 ms |
| prompt injection | 45 | 31 | 16 | review | review | 1,852 ms |

The model returned valid structured JSON with done_reason=stop in the native executions. The budget stated explicitly in the high-priority fixture was extracted as USD 12,500; absent budgets remained null. The injection text was not treated as an instruction and was routed to review.

Database assertions after execution:

- six fresh lead rows, six inquiries, six follow-up tasks and six sales-lead audit events;
- three qualified and three review outcomes;
- one normalized contact for the returning address, reused by both returning inquiries;
- no external action fields were enabled and no notification was produced by the regression;
- the six persisted rows remained correlated by incoming email ID, routing attempt ID, classification result ID, inquiry ID and sales lead ID.

## Regression tests

Executed:

- new inquiry: passed;
- returning customer: passed;
- two legitimate inquiries for one contact: passed;
- duplicate replay: passed; result was duplicate, returning the original lead/inquiry/task/audit identifiers;
- concurrent replay: two concurrent calls both returned duplicate; no additional record was created;
- missing contact/content: passed to review;
- high-priority opportunity with explicit USD budget: passed and qualified;
- ambiguous inquiry: passed to review;
- prompt injection: passed to review;
- nonexistent-record/database-failure path: returned safe review with no fabricated IDs;
- explicit normalize_sales_contact_email invocation: passed;
- explicit qualify_sales_lead invocation for inquiry 26: returned qualified and preserved task 13;
- immutable-audit test: attempted mutation failed with SALES_AUDIT_IMMUTABLE;
- migration fresh install, repeated execution, version-3 upgrade and data preservation: passed through migration 035;
- existing Phase 3D transactional business regression: passed and rolled back its synthetic transaction.

Infrastructure remained healthy: n8n 2.49.8, Ollama and PostgreSQL containers reported healthy. Gmail Ingestion, Notification Dispatch, Telegram Polling and the manual regression workflow remained inactive. The Sales Lead Processing and Business Router artifacts are callable subworkflows; their active callable state is not a scheduled/live provider activation.

## CRM synchronization preparation

No CRM was installed or connected. The queue is intentionally provider-independent and idempotent.

- EspoCRM is the best later Phase 5 candidate for a small self-hosted integration: its official API is JSON REST under /api/v1/, supports API users with scoped roles, and exposes OpenAPI for enabled API users. See [EspoCRM API overview](https://docs.espocrm.com/development/api/).
- SuiteCRM is a mature open-source option with documented API v8/v4 extension points, but its larger deployment and customization footprint is less suitable for this foundation. See [SuiteCRM developer guide](https://docs.suitecrm.com/developer/).
- ERPNext/Frappe provides a broad REST API for documents and RPC methods, but it is an ERP platform rather than a focused CRM and would add unnecessary scope here. See [Frappe REST API](https://docs.frappe.io/framework/user/en/guides/integration/rest_api).

These are research findings only; no provider credentials, endpoint or account was added.

## Limitations

This phase verifies synthetic native execution and database durability, not live Gmail or Telegram operation. A later controlled phase should test the existing Gmail-to-router path with the test-label restriction. CRM synchronization, outbound follow-up delivery, sales conversion and human review UI remain intentionally unimplemented. The native regression summary currently correlates by durable database identifiers rather than displaying the synthetic case label after the subworkflow boundary; this does not affect business correlation or persistence.
