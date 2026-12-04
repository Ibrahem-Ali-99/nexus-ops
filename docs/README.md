# NEXUS OPS documentation

Task-oriented documentation for installing, operating and evaluating NEXUS OPS.

NEXUS OPS is a self-hosted business operations automation platform that combines workflow orchestration, local AI inference, deterministic business rules and human-controlled approvals.

## Getting started

| Document | Purpose |
| --- | --- |
| [Product overview](product/overview.md) | Capabilities and operating model |
| [Deployment guide](deployment-guide.md) | Installation and controlled localhost posture |
| [Configuration reference](configuration-reference.md) | Versions, ports, volumes, prompts, workflow IDs |

## Architecture and product media

| Document | Purpose |
| --- | --- |
| [Architecture](architecture.md) | System boundaries and services |
| [Product media](product/media/README.md) | Diagrams and screenshot locations |
| [Product walkthrough](product/walkthrough.md) | Concise capability walkthrough |
| [Screenshot specification](product/screenshot-specification.md) | Capture requirements for real UI views |

## Administration and operations

| Document | Purpose |
| --- | --- |
| [Operator manual](operator-manual.md) | Dashboard and human supervision |
| [Engineering handover](engineering-handover.md) | Ownership and acceptance criteria |
| [Troubleshooting](troubleshooting-guide.md) | Diagnostics and recovery entry points |
| [Backup and recovery](backup-and-recovery.md) | Backup tooling and restore principles |

## Security

| Document | Purpose |
| --- | --- |
| [Security and deployment checklist](security-deployment-checklist.md) | Localhost vs pilot vs production controls |
| [Publication security](product/publication-security.md) | Public-release blockers and sanitized exports |
| [Interface presentation review](product/interface-presentation-review.md) | Presentation-only dashboard copy corrections (source updated; not deployed) |

## Performance evaluation

| Document | Purpose |
| --- | --- |
| [Performance evaluation](evaluation.md) | How to interpret measured and synthetic results |
| [Technical evaluation](phase-7b-final-evaluation.md) | Consolidated evaluation report |
| [Limitations and future work](phase-7b-5-limitations-and-future-work.md) | Open limitations register |
| [Commercial impact](phase-7b-4-commercial-impact.md) | Calculator and illustrative scenarios only |

## Engineering reference

Selected evaluation reports used by product documentation:

- [Technical evaluation](phase-7b-final-evaluation.md)
- [Limitations and future work](phase-7b-5-limitations-and-future-work.md)
- [Commercial impact](phase-7b-4-commercial-impact.md)
- [Evidence index](phase-7b-5-evidence-index.md)

Additional historical phase and incident records may exist only in the private engineering archive.

## Release information

| Artifact | Purpose |
| --- | --- |
| `release/phase-7c-release-manifest.json` | Machine-readable versions and invariants |
| `release/sanitized-exports/` | Public-packaging copies with personal mailboxes removed |
| `release/proposed-public/STRUCTURE.md` | Proposed clean public repository layout |
| `scripts/package-public-release.py` | Builds the standalone sanitized release directory |

## Operational warnings

- Do not destroy operational Compose volumes (`docker compose down -v` on project `nexus-ops` is forbidden).
- External Gmail, Telegram and CRM publishers remain inactive in the documented localhost posture.
- Synthetic evaluation results are not customer outcomes.
