# NEXUS OPS architecture

NEXUS OPS runs as a localhost-oriented Docker Compose system. Workflow orchestration, local inference, durable business state and the operator dashboard are separated by clear trust boundaries.

```text
Operator browser (loopback)
   ├─ Dashboard :5690 ──► PostgreSQL reporting views
   └─ n8n :5679
          ├─ Ollama (private :11434) · qwen3:8b
          ├─ PostgreSQL (private :5432) · business rules & history
          └─ EspoCRM :5680 (optional profile) · MariaDB (internal network)
```

## Runtime boundaries

- Host publishes only loopback ports for n8n, dashboard and EspoCRM (defaults 5679 / 5690 / 5680).
- PostgreSQL, Ollama and MariaDB have no host port mappings.
- Ollama model data persists in `nexus-ops-ollama-models` and is not shared with unrelated host model stores.
- `n8n_data` and `postgres_data` persist orchestration state and business data.
- EspoCRM uses a dedicated internal network for database traffic.

## Trust model

| Layer | Responsibility |
| --- | --- |
| Local AI | Propose classifications, extractions fields and drafts |
| Deterministic rules | Schema/arithmetic validation, reconciliation, leases, trust-boundary forced review, live gate / floors |
| Human operators | Approve, correct, reject and escalate through the dashboard |
| External actions | Remain gated; inactive by default in the documented localhost posture |

Exact AI match does not authorize payment, ledger post or unsupervised CRM mutation.

## Reliability choices

- Pinned images and digests
- Health checks and `unless-stopped` restart policies
- Migration ledger through **059** (invoice trust boundary)
- Workflow export parity verification
- Release backup tooling with disposable restore drills
- Guards against destructive teardown of operational volumes

## Related diagrams

- [System architecture SVG](product/media/system-architecture.svg)
- [Business lanes SVG](product/media/business-automation-workflow.svg)
- [Trust boundary SVG](product/media/human-approval-trust-boundary.svg)

## Historical notes

Earlier architecture sketches and phase-specific implementation reports remain available under [Engineering reference](engineering/README.md). Prefer this document and the [configuration reference](configuration-reference.md) for current product architecture.
