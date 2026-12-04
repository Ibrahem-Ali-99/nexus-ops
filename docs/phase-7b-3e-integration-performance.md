# Phase 7B.3E — Integration, Performance and Reliability Verification

**Base commit:** `0c8f982` (Phase 7B.3D complete, no production prompt adoption)  
**Runner:** `scripts/run-phase-7b-3e-integration.ps1`  
**Isolated CRM overlay:** `compose.integration-7b3e.yaml`

## Executive summary

| Area | Result |
|------|--------|
| CRM `retry_limit_enforced` discrepancy | **Fixture bug**, not production defect — fixed in `tests/phase-7b-3a-crm-lease-recovery.sql` |
| Lease recovery matrix (disposable DB) | **11/11** — `eval/results/phase-7b-3e-lease.json` |
| Production CRM / Postgres | **Unchanged** — invariants before/after, pending digest preserved |
| Native n8n evidence | Executions **2000** (`NxOpsPh7ADoc`), **2001** (`pj2GCCnsN8Hq7kRW`) via MCP manual mode |
| Isolated EspoCRM HTTP | **Not executed** — requires `INTEGRATION_7B3E_*` secrets + API bootstrap |
| `access_lockout_v1` alone | **Not adopted** — no lift on targeted set; historical 021/031 misses are model-side |
| Workflow parity | **Pre-existing drift** on `mQY0O3HhkFk2mtfG` (invoice processing) — not introduced in 7B.3E |
| Production changes | **None** (harness, fixtures, docs, sanitized results only) |

## 1. Retry-limit root cause

7B.3A recorded **11/11** on a **disposable** database. 7B.3D recorded **10/11** on the **operational** database inside a rollback transaction because `retry_limit_enforced` used:

```sql
ORDER BY crm_sync_id LIMIT 1
```

with a loose `OR` filter — on operational data this selected an unrelated **succeeded** historical queue row (lowest `crm_sync_id`), reporting `final_status: succeeded`.

**Fix:** track `target_crm_sync_id` from the bootstrap claim and assert status on that row only. Operational rollback re-run now passes **11/11**. Full analysis: `eval/results/phase-7b-3e-retry-limit-root-cause.json`.

`scripts/run-phase-7b-3d-sales-support-optimization.ps1` now runs the lease matrix on a disposable DB (same as 7B.3A).

## 2. Isolated integration harness

| Component | Purpose |
|-----------|---------|
| `compose.integration-7b3e.yaml` | Disposable EspoCRM (`integration-7b3e` profile); project **`nexus-ops-7b3e`**; cleanup via allowlisted `compose rm -fv espocrm-7b3e*` only |
| `eval/configs/integration-7b3e-native-manifest.json` | Workflow IDs, isolation flags, SQL harness index |
| `eval/integration_7b3e_crm_http.mjs` | Real HTTP to `http://espocrm-7b3e/api/v1` with synthetic markers |
| `eval/integration_7b3e_e2e_performance.mjs` | 6C.2-style synthetic inference timings inside n8n container |
| Rollback SQL suites | No durable operational writes |

Isolation guarantees for default run: no Gmail, Telegram, outbound email, payments, or operational EspoCRM mutations.

## 3. Native execution evidence

Recorded in `eval/results/phase-7b-3e-native-executions.json`:

| Execution | Workflow | Elapsed | Status |
|-----------|----------|--------:|--------|
| **2000** | `NxOpsPh7ADoc` | ~1.26 s | success |
| **2001** | `pj2GCCnsN8Hq7kRW` | ~1.54 s | success |

**Incomplete:** full email→finance→sales→support chains as single native parents; CRM sync workflow `r2iM2NWLMujhHbFx` blocked on operational CRM. SQL regressions and 7B.2D component baselines cover adapter logic separately.

**Note:** CLI `n8n execute` conflicts with the running service (port 5679); MCP `execute_workflow` manual mode was used.

## 4. CRM HTTP (isolated)

`eval/results/phase-7b-3e-crm-http.json` documents the blocked run. To complete:

1. Set `INTEGRATION_7B3E_*` in environment (see `.env.example`).
2. Provision API user on isolated EspoCRM; set `INTEGRATION_7B3E_ESPO_API_KEY`.
3. Re-run without `-SkipIsolatedCrm`.

## 5. Performance (synthetic, Ollama `qwen3:8b`, `OLLAMA_NUM_PARALLEL=1`)

`eval/results/phase-7b-3e-e2e-performance.json` (12 warm samples):

| Stage | Measurement |
|-------|-------------|
| Cold start | ~2995 ms |
| Warm inference p50 | ~2928 ms |
| Warm inference p95 | ~3066 ms |
| Email intake inference (8 rows) | **p95 unmeasured** (n&lt;12 policy) |
| Model resident after warm | **yes** (`OLLAMA_KEEP_ALIVE=10m`) |

Do **not** conflate these with 7B.2D direct component tables.

## 6. Inference / residency recommendation

Maintaining **model residency** with existing `OLLAMA_KEEP_ALIVE=10m` avoids repeated ~3 s cold loads during mixed micro-batches. **No change** to hardware, `OLLAMA_NUM_PARALLEL`, or model selection — measured benefit does not justify additional VRAM pressure beyond current policy.

## 7. Support lockout narrow probe

Dataset: `eval/datasets/support-lockout-7b3e-val-v1.jsonl`.  
Policy evaluation: `eval/results/phase-7b-3e-support-lockout-policy.json`.

- **021 / 031:** both policies predict **high** on deterministic rules — historical misses are **not** fixed by `access_lockout_v1` alone (model/prompt extraction).
- **Adoption:** **rejected** (`access_lockout_v1` does not beat baseline; misleading-urgency control still over-prioritizes).

## 8. Security regressions

Unit/SQL rollback suites passed in runner (untrusted text, invoice trust, CRM sync, orchestration, monitoring, lease matrix). Phase 7A invariants passed before and after.

## Release blockers (unchanged)

- Sales/support prompt quality targets (7B.3D).
- Invoice native vs export **drift** on `mQY0O3HhkFk2mtfG`.
- Isolated EspoCRM HTTP evidence not yet collected without operator bootstrap.

## Rollback

Remove harness artifacts only. Disposable CRM: `docker compose --project-name nexus-ops-7b3e -f compose.integration-7b3e.yaml --profile integration-7b3e stop espocrm-7b3e-daemon espocrm-7b3e espocrm-7b3e-db` then `rm -fv` those services only (see `scripts/docker_resource_guard.py`). **Never** `down -v` on project `nexus-ops`.

---

*Stop line: Phase 7B.3E complete — do not start independent final validation.*