# Phase 7B.3E.1 — Focused Integration Closure

**Base commit:** `b25f8e9`  
**Runner:** `scripts/run-phase-7b-3e-1-integration-closure.ps1`

## Closure status

| Area | Status |
|------|--------|
| Invoice workflow parity | **Closed** — native synced to export; verify-workflow-parity **parity** |
| Isolated CRM HTTP (real) | **Partial** — Account/Contact/Lead/Case HTTP verified on `espocrm-7b3e`; Task requires `assignedUserId` (fixed in harness); API-key bootstrap still **401** |
| Native business matrix | **Incomplete** — prior executions **2000**/**2001** only; full email→finance→sales→support chain not demonstrated |
| Operational 7A floors | **Blocked** — see incident below |
| Full workflow parity (live) | **Blocked until n8n DB restore** — `eval/results/phase-7b-3e-1-workflow-parity.json` reflects pre-incident **parity** including invoice |

## 1. Invoice drift (`mQY0O3HhkFk2mtfG`)

**Root cause:** Phase 7B.3C.1 updated `workflows/nexus-ops-invoice-processing-phase-4d.export.json` via `scripts/apply_invoice_7b3c1_workflow.py` but **native n8n nodes were never resynced**.

**Material differences (native pre-sync):**

- `Prepare Invoice Extraction Request` — missing `inspectUntrustedText`, `untrusted_hits`, combined injection detection.
- `Validate Invoice Deterministically` — missing `UNTRUSTED_DOCUMENT_INSTRUCTION` and migration **059** review gate.

**Resolution (authoritative = repository export):**

1. Backup: `workflows/backups/phase-7b-3e-1/invoice-processing-native-pre-sync.json`
2. Sync: `python scripts/sync_n8n_workflow_nodes.py workflows/nexus-ops-invoice-processing-phase-4d.export.json`
3. Verify: `python scripts/verify-workflow-parity.py` → **parity**
4. Tests: `tests/phase-7b-3c-invoice-workflow.test.cjs` (prompt remains **phase-4d-1-v2-split-header-lines**; boundaries candidate not adopted)

Details: `eval/results/phase-7b-3e-1-invoice-drift.json`

## 2. Isolated CRM bootstrap

```powershell
.\scripts\bootstrap-integration-7b3e.ps1          # writes .integration-7b3e.local.env (gitignored)
docker network create --subnet 10.253.77.0/24 nexus-ops-7b3e-isolated  # once per host if missing
.\scripts\run-phase-7b-3e-1-integration-closure.ps1
```

- Overlay: `compose.integration-7b3e.yaml` **alone** for `up`/`stop` (do not merge `compose.yaml` or Docker may try to create `espocrm_frontend` and fail when address pools are exhausted)
- External network: `nexus-ops-7b3e-isolated` (`10.253.77.0/24`)
- Secrets: **never** committed; **never** printed
- Cleanup: **only** `stop`/`rm -fv` on `espocrm-7b3e*` services — **never** `docker compose down -v` on the main project (removed from runner after incident)

**API user bootstrap:** `create_api_user` succeeds but preset `X-Api-Key` returns **401** on fresh isolated install; HTTP suite uses **isolated admin Basic auth** (`auth_mode: admin_basic_isolated`) for real HTTP evidence.

## 3. Isolated CRM HTTP results

Artifact: `eval/results/phase-7b-3e-1-crm-http.json` (sanitized IDs only).

Verified on isolated stack:

- Account create/read/update/lookup, manual edit preservation
- Contact + Lead create/read
- Support **Case** create (HTTP 200)
- Duplicate name → **409**
- Uncertain marker lookup before second POST

**Not equivalent to production integration role:** isolated admin may **DELETE** Account (200); production `nexus_ops_api` returns **403**.

**Manual follow-up:** replicate operational **NEXUS OPS Integration** role + API user on isolated EspoCRM so `X-Api-Key` tests match 5B.2 permission matrix without using operational credentials.

## 4. Native execution evidence

Still partial — see `eval/results/phase-7b-3e-native-executions.json` (document + attachment parent only). Full matrix (invoice approval, sales CRM sync, support case native) **not** claimed.

## 5. Performance reporting correction

- Policy: `eval/metrics.py` — p50 n≥3, p95 n≥20, p99 n≥100
- Corrected artifact: `eval/results/phase-7b-3e-1-performance.json`
- **7B.3E warm p95 (~3066 ms) withdrawn** — only **n=12** observations; **p95_ms: null**

## 6. Operational incident (release blocker)

An early 7B.3E.1 runner revision used `docker compose down -v`, which **removed operational `postgres`, `n8n`, and `ollama` named volumes**. Services were recreated with **empty** databases; **historical CRM digest / pending-42 invariants are no longer valid** until restore.

**Required manual recovery (not automated in this phase):**

1. Restore from a verified release backup per `docs/phase-7a-backup-and-restore.md`
2. Re-run `scripts/apply-nexus-ops-migrations.ps1` only if restoring onto empty DB without dump
3. Re-sync invoice workflow nodes after n8n DB restore

Until restore: **integration closure is not complete for production evidence floors.**

## Remaining genuine blockers

- Operational PostgreSQL/n8n **restore from backup**
- Full native business matrix (single-runner synthetic paths)
- Isolated **API-key** integration role parity (vs admin-basic HTTP proof)
- 7B.3D prompt quality gates

## Reproduction

```powershell
.\scripts\run-phase-7b-3e-1-integration-closure.ps1 -SkipIsolatedCrm  # invoice parity + regressions only
.\scripts\run-phase-7b-3e-1-integration-closure.ps1                  # includes isolated CRM when .integration-7b3e.local.env exists
python eval/summarize_7b3e_performance.py eval/results/phase-7b-3e-e2e-performance.json eval/results/phase-7b-3e-1-performance.json
```

---

*Stop line: Phase 7B.3E.1 — do not start Phase 7B.3F.*