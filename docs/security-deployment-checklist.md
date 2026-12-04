# NEXUS OPS security and deployment boundaries

Three postures. Check items are requirements, not claims of completion for broader production.

## A. Controlled localhost deployment (current target)

| Control | Required state |
| --- | --- |
| Host binds | Loopback only (`127.0.0.1`) for n8n, EspoCRM, dashboard |
| Live gate | Closed |
| Gmail / Telegram / CRM job / SLA / monitoring publishers | Inactive |
| PostgreSQL / Ollama / MariaDB | No host ports |
| Secrets | Git-ignored; ACL on Windows where applied |
| Invariants | Floors, historical CRM digest, closed gate |
| Workflow parity | 23/23 |
| Destructive volume commands | Prohibited on `nexus-ops` |
| ATLAS | Untouched |

**Status:** Localhost readiness accepted under prior verification evidence. Documentation packaging milestones did not re-execute runtime checks.

## B. Human-supervised business pilot (additional)

| Requirement | Notes |
| --- | --- |
| Operator training on review queues | [Operator manual](operator-manual.md) |
| Mandatory human verification of invoice money fields | Exact match ≠ pay authority |
| Mandatory human review of support drafts before any send path | Draft heuristics ≠ quality sign-off |
| Written activation plan per external channel | One channel at a time |
| Backup schedule + off-host encrypted copy of encryption key | [Backup and recovery](backup-and-recovery.md) |
| Incident runbook rehearsed on disposable resources | Drill ≠ cutover |
| Monitoring ownership | Who watches health and queues |
| Change control for prompts/workflows | Frozen configs remain default |

Pilot still assumes private network / loopback or equivalent strong network control.

## C. Broader production deployment (not claimed ready)

Unresolved / incomplete requirements:

| Area | Gap |
| --- | --- |
| Gmail OAuth scope confirmation | Screenshot phrases recorded; Google scope URIs unconfirmed; adapter defaults include modify/compose — **do not reconnect casually** |
| External workflow activation | Not authorized under current freeze/demo posture |
| TLS and remote access | Local HTTP only; need authenticated HTTPS reverse proxy, network controls, threat model |
| Vendor image advisories | Residual advisories accepted for localhost; block broad production until patched compatible images or written acceptances |
| Production backup custody | Off-machine escrow, signing, external failover untested |
| Access governance | Multi-operator RBAC, SSO, break-glass beyond single local operator |
| Monitoring and availability | No production SLO/SLA; single-host Compose |
| CRM HTTP uncertain-write recovery | PostgreSQL lease reclaim proven in fixtures; live EspoCRM HTTP reconciliation not demonstrated |
| Financial / support human review | Process and staffing must be explicit; AI assistance is not autonomy |
| Clean-machine install verification | Not performed in Phase 7C |

## Non-claims

- Not unrestricted production ready
- Not injection-immune
- Not a substitute for financial controls or legal review
- Not proven customer ROI ([commercial impact](phase-7b-4-commercial-impact.md))

## Related

- [Deployment guide](deployment-guide.md)
- [Final evaluation](phase-7b-final-evaluation.md)
- [Engineering handover](engineering-handover.md)
