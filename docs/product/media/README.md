# Product media

Repository-local diagrams and captured application screenshots for NEXUS OPS.

## Diagrams

| Asset | Description |
| --- | --- |
| [nexus-ops-banner.svg](nexus-ops-banner.svg) | Product banner |
| [system-architecture.svg](system-architecture.svg) | System architecture |
| [business-automation-workflow.svg](business-automation-workflow.svg) | Business automation lanes |
| [human-approval-trust-boundary.svg](human-approval-trust-boundary.svg) | Approval and trust boundary |

## Application screenshots

Captured from the running localhost dashboard (presentation bundle deployed) at 1920×1080 with the **Synthetic** origin filter. Store under [`docs/assets/screenshots/`](../../assets/screenshots/).

| File | View |
| --- | --- |
| [operations-overview.png](../../assets/screenshots/operations-overview.png) | Operations overview |
| [email-intelligence.png](../../assets/screenshots/email-intelligence.png) | Email intelligence / inbox |
| [finance-operations.png](../../assets/screenshots/finance-operations.png) | Finance and invoice reconciliation |
| [sales-operations.png](../../assets/screenshots/sales-operations.png) | Sales operations |
| [customer-support.png](../../assets/screenshots/customer-support.png) | Customer support |
| [approval-workspace.png](../../assets/screenshots/approval-workspace.png) | Human approval workspace |
| [operational-monitoring.png](../../assets/screenshots/operational-monitoring.png) | Monitoring |

Capture guidance: [screenshot specification](../screenshot-specification.md).  
Walkthrough: [Product walkthrough](../walkthrough.md).

### Capture notes

- Screenshots are actual UI captures; metrics were not fabricated.
- Provenance badges remain visible (`Synthetic`).
- Representative n8n canvas capture was **not** available in this acceptance pass because owner credentials for the n8n editor UI were not present for read-only automation. Use the architecture diagrams above for orchestration context until an approved n8n UI capture is added.
