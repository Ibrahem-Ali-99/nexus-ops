# NEXUS OPS operator manual

**Audience:** Operators supervising the localhost demonstration stack.  
**UI:** Operations dashboard at `http://127.0.0.1:5690` (default).  
**Engine:** n8n remains the automation runtime; the dashboard is the supervised review surface.

Related product docs: [Architecture](architecture.md) · [Configuration reference](configuration-reference.md) · [Security checklist](security-deployment-checklist.md).

## Sign-in

1. Confirm dashboard container is healthy.
2. Open the loopback URL.
3. Sign in with the operator password from `.dashboard-local/operator-password.txt` (or your password manager).
4. Session is HttpOnly, SameSite-Strict, in-memory; restarting the dashboard revokes it.

## Dashboard overview (`/`)

Shows compact counts, email volume/classification charts, business outcomes, outstanding SLA milestones, notification eligibility summaries, and recent activity. Use origin filters carefully:

- **synthetic** — fixtures / test provenance
- **historical** — pre-cutoff retained records
- **live** — controlled demonstration provenance (still subject to closed live gate for outbound)
- **unattributed** — insufficient provenance

Freshness timestamps reflect the reporting snapshot, not a live mailbox poll.

## Email triage (`/inbox`)

Inspect intake records, classification, routing outcomes, and linked business objects.

| Mode | Behavior |
| --- | --- |
| Automatic (selective review policy) | High-confidence eligible routes may proceed without operator touch |
| Human review | Injection, mixed evidence, unsupported category evidence, or policy holds |
| Disabled in demo posture | Live Gmail polling / publishing ingestion workflow |

**AI interpretation:** Classification is a model proposal plus deterministic gates. Review holds are safety features, not failures. Do not treat synthetic holdout accuracy as production mailbox performance ([performance evaluation](evaluation.md)).

## Finance and invoice review (`/finance`, `/review`)

Review invoice numbers, suppliers, amounts, validation, reconciliation, and approvals.

| Layer | Operator expectation |
| --- | --- |
| Extraction | Assistive; verify fields — especially scans (0% exact on 7B.3F scanned bucket) |
| Reconciliation | Deterministic PO/GR/arithmetic; mismatches require human path |
| Trust boundary | Instruction-like document text forces review; blocks approve eligibility |
| Payment | Not automated in demonstration |

**Never** treat document exact match or `validation_status=valid` as permission to pay.

## Sales and CRM (`/sales`, monitoring CRM queues)

Review inquiries, qualification, budgets/timelines, and CRM sync states.

| Automatic / assisted | Human confirmation |
| --- | --- |
| Field extraction proposals | Correct paraphrase-sensitive fields |
| Qualification / CRM decision suggestions | Confirm before trusting CRM readiness |
| Lease/claim machinery | Investigate stuck leases via approved recovery actions only |

Live EspoCRM write campaigns are out of demonstration posture. Exact record match on holdouts was 45%; decision accuracy was higher — correct fields before CRM reliance.

## Support tickets and SLA (`/support`)

Review priority, category, SLA milestones, Case references, and draft state.

| Item | Requirement |
| --- | --- |
| Priority / category | Model-assisted; confirm critical incidents |
| Draft replies | **Human review required** before any send path |
| Automated draft safety checks | Heuristics only; not a substitute for human judgment |
| SLA monitor workflow | Remains inactive in demo posture |

## Human approval (`/review`)

Central queue for approvals, invoice discrepancies, sales qualification holds, support association review, CRM review, and draft review. Act only through authorized dashboard actions; do not bypass with ad hoc database edits.

## Monitoring and audit (`/monitoring`, `/audit`)

- Monitoring: CRM queue attempts, notification delivery evidence, processing errors, local reachability health.
- Audit: allowlisted audit rows linked to originating business records.

EspoCRM database/daemon remain “unprobed” in dashboard health by design; use Compose health independently.

## What remains disabled (controlled demonstration)

- Live gate open / live-eligible outbound notices
- Published Gmail ingestion and selective attachment live paths
- Telegram dispatch / poll workflows
- Background CRM job and SLA/monitoring publishers listed in [configuration reference](configuration-reference.md)
- Payments and public TLS endpoints

## Safe reading of AI results

1. Treat model JSON as untrusted input to deterministic validators.
2. Prefer review when confidence is saturated or evidence is mixed.
3. For invoices, always verify identity and money fields.
4. For support drafts, edit tone, facts, and commitments before any delivery channel exists.
5. When unsure, leave the item in review — that is the designed default.

## Related

- [Troubleshooting](troubleshooting-guide.md)
- [Security deployment checklist](security-deployment-checklist.md)
- [Commercial calculator](phase-7b-4-commercial-impact.md) (planning only; not operator ROI proof)
