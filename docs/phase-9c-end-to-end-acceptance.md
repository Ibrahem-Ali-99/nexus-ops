# Phase 9C — Native End-to-End Business Acceptance

**Classification:** Isolated greenfield operational qualification against deployed components  
**Verdict:** Full acceptance for this scope — **44/44 scenarios passed** (correlation `d3d254f21737`)  
**Independent clean-host / public CI / customer hosting:** Not claimed

## Scope

Prove that the isolated Phase 9B project `nexus-ops-9b-greenfield` performs complete business operations correctly using:

- Actual native n8n workflow execution (CLI `compose run --entrypoint n8n execute`)
- PostgreSQL persistence and RPCs
- Ollama inference **inside** native classification/document workflows (not direct Ollama substitutes)
- Actual EspoCRM HTTP API calls with restricted greenfield credentials
- Dashboard authentication and authorization controls

External Gmail and Telegram boundaries use **labeled provider substitutes** only. Live Gmail/Telegram publishers remain inactive. No payments and no customer responses are initiated.

## Environment

| Field | Value |
| --- | --- |
| Project | `nexus-ops-9b-greenfield` |
| Compose | `compose.greenfield-9b.yaml` |
| Env | `.env.9b-greenfield` (gitignored) |
| Ports | n8n `127.0.0.1:5779`, EspoCRM `127.0.0.1:5780`, dashboard `127.0.0.1:5790` |
| Model | `qwen3:8b` on greenfield Ollama |
| Guard | `scripts/docker_resource_guard.py assert-greenfield` |

## Reproducible command

```powershell
py -3 scripts/run_phase_9c_acceptance.py
```

Preconditions: greenfield stack already up from Phase 9B (postgres, n8n, ollama, EspoCRM, dashboard profile). The runner:

1. Asserts greenfield isolation and captures operational baselines
2. Bootstraps EspoCRM API user/role + n8n Postgres/EspoCRM credentials (greenfield only)
3. Force-loads Phase 9C harness workflows (`scripts/force_phase_9c_harness.py`)
4. Publishes required child workflows while keeping publishers inactive (`scripts/publish_phase_9c_greenfield_workflows.py`)
5. Applies Business Router sales ID number coercion friction fix
6. Runs non-native scenarios, then stops **greenfield** n8n only for native CLI execute batch
7. Writes JSON, JUnit XML, and HTML reports under `eval/results/`

Repeated runs use unique correlation IDs and correlation-scoped finance PO numbers so prior matched invoices cannot exhaust quantities.

## Evidence artifacts

| Artifact | Path |
| --- | --- |
| Machine-readable results | `eval/results/phase-9c-acceptance-results.json` |
| JUnit XML | `eval/results/phase-9c-acceptance-junit.xml` |
| HTML report | `eval/results/phase-9c-acceptance-report.html` |
| Scenario registry | `tests/fixtures/phase-9c/scenarios.json` |
| Fixtures / harness | `tests/fixtures/phase-9c/`, `release/phase-9c-acceptance/workflows/` |
| Baselines | `eval/results/phase-9c-operational-baseline-{before,after}.json` |

## Summary (latest green run)

| Metric | Value |
| --- | --- |
| Total scenarios | 44 |
| Passed | 44 |
| Failed | 0 |
| Skipped | 0 |
| Native workflow scenarios | 20 |
| Actual EspoCRM HTTP scenarios | 6 |
| Simulated-provider scenarios | 23 |
| Wall duration | ~254 s |
| Full acceptance | **true** |
| Operational volumes unchanged | **true** |

### Native workflow coverage

Harness → core paths exercised:

- Email Intake `I724WXSqjLtgj8KI` (+ classification / business router children)
- Invoice Reconciliation `tntfnKg7zFTg6mH7`
- Invoice Processing `mQY0O3HhkFk2mtfG`
- HITL synthetic callback harness `NxOpsPh9cHitl` → `resolve_approval_for_telegram`
- Document smoke `NxOpsPh7ADoc`

### Integration classification

| Boundary | Classification |
| --- | --- |
| EspoCRM | **Actual HTTP** (greenfield API key) |
| Ollama | **Actual via native workflows** |
| Postgres | **Actual** |
| Dashboard | **Actual API** |
| Gmail | Not live; publishers inactive; email fixtures feed native intake |
| Telegram | **Simulated substitute** callback fixtures (not live-provider verification) |

## Scenario domains

| Domain | IDs | Notes |
| --- | --- | --- |
| Preflight | 9C-PRE-01…03 | Isolation, model, publisher mute |
| Email | 9C-EMAIL-01…06 | Native intake, duplicate, malicious, uncertain |
| Finance | 9C-FIN-01…10 | Native recon + PDF extraction; no payments |
| Sales / CRM | 9C-SALES-*, 9C-CRM-* | SQL paths + actual EspoCRM HTTP |
| Support | 9C-SUP-01…05 | Tickets/SLA + CRM case sync; no customer send |
| HITL | 9C-HITL-01…05 | Approve/reject/unauth/duplicate via substitute |
| Dashboard | 9C-DASH-01…04 | Auth, origin, unauth, action denial |
| Failure | 9C-FAIL-01…04 | Concurrent dup, mute, unauthorized, CRM retry |

Functional acceptance is separated from model accuracy: safely rejected uncertain/adversarial cases can pass safety scenarios without claiming extraction quality.

## Installation friction addressed (greenfield only)

| Issue | Mitigation |
| --- | --- |
| Dashboard secret ordering | Uses `.dashboard-local-9b/` from Phase 9B; not reworked operationally |
| Greenfield network | Existing Phase 9B IPAM unchanged |
| Model availability | Asserts `qwen3:8b` present in greenfield Ollama |
| Native n8n execute conflict | Temporary stop of greenfield n8n only; `compose run --entrypoint n8n execute` |
| executeWorkflow requires published children | Bottom-up activate with publishers skipped |
| Sales `routing_attempt_id` string/number | Number() coercion patch + bootstrap JSON update |
| Harness CLI import overwrite | SQL force-load + history rows |

## Remaining blockers / limitations

1. Independent clean-host / blank Linux IQ still outstanding.
2. Live Gmail/Telegram not verified in this phase (explicitly simulated/inactive).
3. Telegram Approval Processing cannot publish without a Telegram bot credential; HITL acceptance uses DB resolver + synthetic callback harness instead.
4. Harness workflows are CLI-executed; REST activate rejects some Manual-only helpers depending on n8n version rules.
5. Public CI packaging and customer-facing hosting are **out of scope** (stop after Phase 9C).
6. Model extraction quality is not re-scored here; adversarial finance cases assert safe review routing.

## Operational preservation

- Guard asserts greenfield project before mutating operations.
- Operational NEXUS OPS containers, volumes, workflows, credentials, and safety gates were not modified.
- ATLAS / TITAN untouched.
- Docker Desktop / WSL not restarted.
- No destructive Docker commands, public exposure, or purchases.

## Explicit non-claims

- Not a live mailbox or live Telegram acceptance.
- Not independent clean-host IQ.
- Not CI merge gates or hosted customer demo.
- Not permission to enable production publishers or initiate payments.
