# NEXUS OPS engineering handover checklist

Transfer package for maintaining the frozen self-hosted platform.

## Prerequisites

- [ ] Access to the Git repository at the agreed release commit
- [ ] Docker Desktop / Engine with Compose v2 and GPU support for Ollama
- [ ] PowerShell 7 (Windows) or Bash (POSIX)
- [ ] Real Python 3 interpreter for backup/parity scripts
- [ ] Authorization to read protected `.env` / `.dashboard-local/` / backup custody (not in Git)
- [ ] Read [documentation index](README.md)

## Configuration ownership

| Area | Owner role | Artifact |
| --- | --- | --- |
| Compose & images | Platform engineer | `compose.yaml`, Dockerfiles |
| Secrets & ACLs | Platform engineer | `.env`, rotation scripts |
| Workflows / prompts | Automation engineer | `workflows/`, frozen prompt versions |
| Migrations | Platform + automation | `database/migrations/` through **059** |
| Dashboard | Platform engineer | `dashboard/`, `init-dashboard.ps1` |
| Evaluation / commercial models | Evaluation owner | `eval/`, `docs/phase-7b-*` |
| Backup custody | Named operations owner | `.release-backups/` + offline escrow |

## Credential provisioning

- [ ] Compose secrets initialized (`init-secrets.ps1` / `.sh`) — do not commit
- [ ] Independent escrow of `N8N_ENCRYPTION_KEY`
- [ ] n8n owner account + provider credentials in UI only
- [ ] Dashboard operator password retrieved once into password manager
- [ ] EspoCRM admin and API user provisioned with least privilege
- [ ] No PATs or secrets stored in Git or chat logs

## Installation verification

- [ ] `docker compose ps` — expected services healthy
- [ ] Migrations ledger **059**
- [ ] `py -3 scripts/verify-workflow-parity.py` → 23/23
- [ ] Ollama model digest matches configuration reference
- [ ] `tests/phase-7a-invariants.sql` pass on operational DB (gate closed; floors; digest)
- [ ] Dashboard sign-in on loopback
- [ ] **Note:** Phase 7C did not re-run these; perform on the live host before accepting handover

## Workflow publication states

- [ ] Live gate closed
- [ ] Inactive IDs listed in [configuration reference](configuration-reference.md) remain unpublished
- [ ] Demo uses manual/synthetic triggers only
- [ ] No Gmail reconnect without explicit scope confirmation

## Backup responsibilities

- [ ] Schedule `scripts/release-backup.py backup`
- [ ] Run periodic `verify` / `drill` on disposable resources
- [ ] Store offline encrypted copy of backup + encryption key
- [ ] Understand guards do not replace custody ([troubleshooting](troubleshooting-guide.md))
- [ ] Know operational restore path: [backup and recovery](backup-and-recovery.md)

## Known limitations

See [limitations register](phase-7b-5-limitations-and-future-work.md) and [security checklist](security-deployment-checklist.md). Headline: invoice OCR/scan gap; sales exact-match brittleness; inactive external paths; no proven customer ROI; broader production blockers remain.

## Operational acceptance criteria (localhost demo)

- [ ] Seven services healthy; loopback binds only
- [ ] Invariants green; parity 23/23; migration 059
- [ ] Operators can triage via dashboard without publishing external workflows
- [ ] Destructive volume commands understood as forbidden
- [ ] Backup ID recorded and verify/drill evidence retained

## Escalation

| Severity | Example | Path |
| --- | --- | --- |
| Sev-1 | Operational volume loss | Stop writes; follow incident operational recovery; do not `down -v` |
| Sev-2 | Parity drift / migration failure | Freeze publishes; restore from exports; escalate platform |
| Sev-3 | Single service unhealthy | Logs + single-service restart; check deps |
| Security | Suspected secret exposure | Rotate per 7A procedures; invalidate tokens; prefer OAuth MCP |

## Future maintenance responsibilities

- Image upgrades only with disposable test + written acceptance (currently blocked for broad production)
- Prompt changes only via frozen-val-first evaluation protocol (Phase 7B methodology)
- Commercial assumptions updated only with measured time-study inputs (`eval/commercial/`)
- No ATLAS modifications from this product line without separate program

## Essential links

- [Product overview](product/overview.md)
- [Technical evaluation](phase-7b-final-evaluation.md)
- [Performance evaluation](evaluation.md)
- [Commercial impact & calculator](phase-7b-4-commercial-impact.md) (`eval/commercial/run_calculator.py`)
- [Deployment guide](deployment-guide.md)
- [Publication security](product/publication-security.md)
- [Engineering reference](engineering/README.md)
