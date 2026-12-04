# NEXUS OPS product walkthrough

Concise operator-facing walkthrough of implemented capabilities. This document does not trigger workflows, inference campaigns or external publishers.

## 1. Incoming business communication

Inbound messages enter through the email intake lane and become durable business records in PostgreSQL. The operations dashboard surfaces inbox rows with classification, routing state and provenance (`live`, `synthetic`, `historical`, `unattributed`) so operators can tell controlled operational traffic apart from evaluation fixtures.

External Gmail publishers remain inactive in the documented localhost posture.

## 2. Intelligent classification and routing

Local Ollama inference (`qwen3:8b`) proposes structured classifications. Deterministic rules and selective-review policy decide automatic routing versus human hold. High-impact errors among automatic routes were measured at zero on the synthetic email holdout used for evaluation; production mailbox performance remains unproven.

## 3. Invoice processing and reconciliation

Finance workflows assist extraction of invoice fields, then deterministic reconciliation compares evidence against purchase-order expectations. Trust-boundary controls and migration **059** keep untrusted document text from becoming payment authority. Matched, discrepant and review states appear in the Finance workspace for supervised follow-up.

## 4. Sales qualification and CRM integration

Sales inquiries receive field extraction, qualification assistance and CRM readiness signals under lease/claim controls. EspoCRM synchronization is gated; historical pending CRM rows and digest invariants remain part of the freeze baseline. Operators review readiness in Sales before consequential CRM writes.

## 5. Support ticket processing and SLA management

Support tickets receive category and priority assistance plus draft suggestions that require human draft review. SLA milestones and overdue indicators appear in Overview and Support views. Outbound customer messaging is not unsupervised.

## 6. Human-controlled approvals

The Human Review workspace concentrates decisions, exceptions and drafts awaiting an operator. AI proposals never authorize payment, unsupervised CRM writes or outbound messages on their own. Dashboard scoped actions, when enabled, still operate inside privilege-separated database roles.

## 7. Operational monitoring and auditability

System Monitoring exposes service reachability, queue health, latency samples and delivery metadata without activating external publishers. The Audit Log links allowlisted events back to business records for investigation. Release backup tooling supports disposable verification; clean-machine deployment of a public snapshot remains a separate owner verification step.

## Grounding notes

- Measured figures cited elsewhere (email holdout, invoice reconciliation fixtures, sales/support scores) are synthetic or fixture-scoped — not customer production outcomes.
- Commercial calculator outputs are illustrative planning aids, not established customer ROI.
- Broader production readiness (TLS, remote access, multi-operator governance, off-host backup custody) remains open.
