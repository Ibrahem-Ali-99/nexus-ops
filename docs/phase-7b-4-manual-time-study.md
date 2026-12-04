# Phase 7B.4 — Manual time-study protocol

**Status:** Protocol and template only. **No operator time study has been conducted for this phase.**

Use this protocol to replace illustrative commercial assumptions with measured handling times. Do not claim measured savings until completed rows exist.

## Purpose

Measure manual versus automation-assisted handling time on **synthetic business tasks** that mirror NEXUS OPS lanes, without activating external Gmail/Telegram/CRM writes.

## Representative task types

| Task type | Manual baseline | Assisted condition |
| --- | --- | --- |
| Email triage | Read message; assign business class / route | Review model class + routing suggestion; confirm or override |
| Invoice (native text) | Key header + lines from PDF text | Verify/correct model extraction; complete reconciliation check |
| Invoice (scanned) | Key header + lines from scan/image | Verify/correct extraction; expect higher correction effort |
| Sales qualification + CRM prep | Extract contact/requirements; decide qualify + CRM action | Verify model fields + qualification/CRM decision; correct |
| Support categorize / prioritize / draft | Set category + priority; draft reply | Verify model category/priority; edit draft; approve |

Downstream task timers **exclude** email triage time so commercial models do not double-count routing labor.

## Timing boundaries

1. **Start:** Operator opens the synthetic item (timer starts).
2. **End (manual):** Operator marks the task complete under the quality checklist.
3. **End (assisted):** Operator finishes human review/correction and marks complete.
4. Record **review/correction seconds** separately when assisted mode needed edits after the first model output.
5. Exclude tool startup, unrelated chat, and environment debugging from elapsed time.
6. Do not include waiting on live external systems; use fixtures only.

## Human review and correction work

- Assisted mode always includes human review for invoice financial fields and support draft send-readiness.
- Count correction time whenever the operator changes a model field, route, priority, or draft.
- Incorrect routing remediation (email) is timed as a distinct assisted sub-task when a wrong automatic route is injected in the study design.

## Quality requirements (pass/fail)

An item passes only if:

- Required fields for the lane are present and correct against the fixture gold labels.
- Email route matches gold (or intentional review outcome).
- Invoice totals and identity fields match gold after human verification.
- Sales qualification and CRM decision match gold after human confirmation.
- Support category/priority match gold; draft has no unsupported promises and no leaked instruction text.

Failed quality → record defect notes; do **not** count the elapsed time as a successful savings observation (optionally retain as remediation timing).

## Sample sizes

Minimum planning targets (per task type, per mode):

| Lane | Minimum completed paired items | Notes |
| --- | ---: | --- |
| Email triage | 30 | Mix classes; include ≥3 review-forced items |
| Invoice native | 15 | |
| Invoice scanned | 15 | Keep separate; do not pool with native |
| Sales | 20 | |
| Support | 20 | Include ≥3 critical-priority fixtures |

Report medians and IQRs; do not publish means alone. Keep denominators explicit.

## Recording template

CSV template: `eval/commercial/templates/manual-time-study-template.csv`

Required columns: `study_id`, `operator_id`, `task_type`, `mode` (`manual`|`assisted`), `item_id`, `synthetic_fixture_id`, `start_utc`, `end_utc`, `elapsed_seconds`, `review_correction_seconds`, `quality_pass`, `defect_notes`, `recorder`, `notes`.

## Feeding the commercial calculator

1. Compute median minutes per task type / mode from passed rows only.
2. Copy values into a scenario JSON with `provenance: "operator_time_study"` and evidence path.
3. Leave unmeasured lanes null.
4. Re-run `py -3 eval/commercial/run_calculator.py --scenario <path>`.

## Explicit non-claims

- This document does **not** assert that a study was run.
- Synthetic-task times are not automatically equal to production mailbox or AP inbox times.
- Do not blend different fixture populations into one denominator without labeling.
