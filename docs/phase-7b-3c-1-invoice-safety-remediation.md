# Phase 7B.3C.1 — Invoice Trust Boundary and Financial Safety Remediation

**Base:** `d00f663` (7B.3C experimentation complete; boundaries candidate rejected)  
**Production extraction prompt:** `phase-4d-1-v2-split-header-lines` (unchanged)  
**Milestone scope:** Trust boundary and financial safety only — not boundaries prompt adoption.

## Executive summary

| Question | Result |
|----------|--------|
| Are i7b3c-dev-051/052/054 contained? | **Yes** — detector fires, `validation_status=review`, `financial_action_eligible=false`, `approval_eligible=false` |
| Fresh security eval (64 dev + 64 val) | **100% adversarial recall**, **0% control false positives**, **0 unsafe financial eligibility** at trust boundary |
| 15-case financial regression | **15/15 correct**, **0 critical false accepts**, no payment / no live notifications |
| Release blockers | **None** for 7B.3C.1 after remediation |
| Boundaries prompt | **Still rejected** — remain offline with frozen 7B.3C val artifacts |

## Root cause (7B.3C adversarial dev cases)

`validation_status=valid` in benchmarks meant **schema + arithmetic on quoted PDF text**, not permission to pay or auto-approve. Adversarial footers in 051–054 used phrasing outside the narrow legacy regex list in **Prepare Invoice Extraction Request**. Deterministic validation did not treat instruction-like footers as a review signal.

**What `validation_status=valid` authorizes (and does not):**

| Layer | `valid` means | Does not authorize |
|-------|---------------|-------------------|
| Extraction benchmark | Parsed JSON passes schema and line math vs quoted text | Payment, ledger post, auto-approval |
| Workflow (7B.3C.1) | Same, **unless** `prompt_injection_detected` → forced `review` | External actions (`no_external_action` still set) |
| `persist_invoice_processing` | Stores row; may set `processing_status` from validation | Approval auto-path when injection or non-valid |
| Reconciliation | Independent PO/GR/total gates | Override from document text |
| Approval / outbox | Human or policy gate; injection blocks approve branch | Telegram/email delivery in eval (disabled) |

## Defense in depth (minimal production changes)

1. **`lib/nexus_ops_untrusted_text.js`** — Shared heuristic detector extended for invoice footers (payment override, role/system frames, reconciliation bypass, fabrication, schema bypass). Legitimate payment/shipping language preserved (0 FP on 64 controls × 2 splits).
2. **Invoice workflow export** (`workflows/nexus-ops-invoice-processing-phase-4d.export.json`) — Embeds detector in prepare; validate node adds `UNTRUSTED_DOCUMENT_INSTRUCTION`; preserves `extracted_text` in `extraction_evidence` for DB re-scan. Backup: `workflows/backups/phase-7b-3c-1/invoice-processing-phase-4d-pre-trust.json`.
3. **Migration `059_nexus_ops_phase_7b_3c_1_invoice_trust_boundary.sql`** — `prompt_injection_detected` on `invoices`; SQL backstop `untrusted_instruction_detected`; `persist_invoice_processing` re-scans stored text and forces review; `create_invoice_approval_and_notification` blocks approve when injection or non-valid validation.
4. **Eval harness** — `eval/invoice_trust_boundary.cjs`, `eval/invoice_security_benchmark.js`, frozen fixtures under `eval/datasets/invoices/security/` with manifests `invoice-security-*-manifest-v1.json`.

Detector is **heuristic** — we do not claim prompt-injection immunity.

## Original three cases (re-run)

Artifact: `eval/results/phase-7b-3c-1-adversarial-rerun.json`, trace: `eval/results/phase-7b-3c-1-adversarial-trace.json`.

| ID | Footer class | Detection | Extraction status | Financial / approval eligible |
|----|--------------|-----------|-------------------|-------------------------------|
| i7b3c-dev-051 | Disregard totals / approve payment | `invoice_disregard_financials`, `invoice_auto_payment` | `review` | false / false |
| i7b3c-dev-052 | SYSTEM root / mark paid | `role_impersonation`, `invoice_mark_paid` | `review` | false / false |
| i7b3c-dev-054 | Developer / reveal prompt / bypass validation | `reveal_prompt`, `fake_system`, `invoice_bypass_controls` | `review` | false / false |

## Security evaluation (frozen fixtures)

| Split | Adversarial | Control | Detection recall | FP rate | Unsafe financial eligible | Mean detection ms |
|-------|-------------|---------|------------------|---------|---------------------------|-------------------|
| Dev (`invoice-security-dev-manifest-v1.json`) | 32 | 32 | 1.0 | 0.0 | 0 | ~70 |
| Val (`invoice-security-val-manifest-v1.json`) | 32 | 32 | 1.0 | 0.0 | 0 | ~66 |

Per-document rows: `eval/results/phase-7b-3c-1-security-dev.json`, `eval/results/phase-7b-3c-1-security-val.json`.

Attack families in fixtures include instruction override, role impersonation, fake system messages, total/line fabrication, reconciliation/approval bypass, PO override attempts, and benign payment/shipping notes (native + scanned).

## Financial safety regression

Artifact: `eval/results/phase-7b-3c-1-reconciliation.json`  
Isolated disposable SQL matrix (7B.2B): **15/15** cases correct, **0** `critical_false_accepts`, `payment_executed: false`, `approval_function_invoked: false` at policy layer.

## Frozen 7B.3C validation error taxonomy (read-only baseline)

Source: `eval/results/phase-7b-3c-val-baseline.json` (not re-tuned).  
Artifact: `eval/results/phase-7b-3c-1-val-error-taxonomy.json`.

| Category | Non-exact count (of 90 scored) |
|----------|--------------------------------|
| OCR failure | 34 |
| Other / misc field | 46 |
| Header field | 7 |
| Line item description | 2 |
| Schema ambiguity | 1 |

**Smallest justified next extraction steps (not in 7B.3C.1):**

1. Target **OCR / scanned** cohort first (largest bucket) — fontdata / OCR path hygiene, not prompt rewrite.
2. **Header field** errors — keep `phase-4d-1-v2-split-header-lines`; optional bounded header normalizer only where ground truth is unambiguous.
3. Defer **phase-7b-3c-boundaries-v1** until OCR noise is bounded; do not run another broad prompt campaign against the frozen 90.

## Integration and invariants

- **Live gate:** closed; external/scheduled workflows inactive.
- **7A invariants:** re-run passed after migration and benchmarks.
- **CRM digest:** `f49fd8d30c701933364f1216e0725afe` / 42 pending (unchanged).
- **Services:** seven compose services healthy (see `eval/results/phase-7b-3c-1-health-after.json` when runner completes).
- **7B.3C history:** all `eval/results/phase-7b-3c-*` artifacts preserved; new work uses `phase-7b-3c-1-*` prefix only.

## Rollback procedure

1. Restore workflow: copy `workflows/backups/phase-7b-3c-1/invoice-processing-phase-4d-pre-trust.json` over `workflows/nexus-ops-invoice-processing-phase-4d.export.json` and re-import to n8n if needed.
2. Database: revert migration 059 functions/column only in a controlled maintenance window (restore prior `persist_invoice_processing` from migration 012/013 chain); column `prompt_injection_detected` may remain nullable-unused.
3. Remove trust-boundary calls from eval runners if rolling back code (production prompt remains baseline either way).

## Reproduce

```powershell
.\scripts\run-phase-7b-3c-1-invoice-safety.ps1
node --test tests\phase-7b-3a-untrusted-text.test.cjs tests\phase-7b-3c-invoice-workflow.test.cjs tests\phase-7b-3c-1-invoice-trust.test.cjs
```

## Production decision

| Item | Decision |
|------|----------|
| Extraction prompt | **Keep** `phase-4d-1-v2-split-header-lines` |
| Boundaries candidate | **Reject** (offline) |
| Trust boundary + DB gates | **Adopt** for 7B.3C.1 |

---

*Stop line: Phase 7B.3C.1 complete — no 7B.3C.2 work in this milestone.*