# NEXUS OPS product overview

NEXUS OPS is a self-hosted business operations automation platform that combines workflow orchestration, local AI inference, deterministic business rules and human-controlled approvals.

## What it does

The platform assists operations teams with inbound email triage, invoice preparation and reconciliation, sales qualification for CRM readiness, and support prioritization — under auditable human supervision.

## Operating model

1. **Workflow orchestration** (n8n) executes versioned business graphs.
2. **Local AI** (Ollama / `qwen3:8b`) proposes structured classifications, extractions and drafts.
3. **Deterministic rules** in PostgreSQL validate, reconcile, lease and gate outcomes.
4. **Operators** review, correct and approve through the operations dashboard.
5. **Optional CRM** (EspoCRM) receives gated synchronization when explicitly enabled.

AI output is treated as untrusted input to policy. Exact model match does not authorize payments, unsupervised CRM writes or outbound customer messages.

## Supported deployment scope

The documented and verified operating posture is a **controlled localhost deployment** with loopback service binds and external publishers inactive by default. Broader internet-facing production requires additional controls described in the [security checklist](../security-deployment-checklist.md).

## Related

- [Architecture](../architecture.md)
- [Installation](../deployment-guide.md)
- [Business operations](../operator-manual.md)
- [Performance evaluation](../evaluation.md)
- [Product media](media/README.md)
