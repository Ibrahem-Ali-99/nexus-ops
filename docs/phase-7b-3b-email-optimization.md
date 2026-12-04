# Phase 7B.3B — Evidence-driven email intelligence optimization

Measured 2026-12-03. Live gate remained closed. Scheduled and external workflows stayed inactive. No Gmail retrieval, Telegram delivery, outbound email, EspoCRM writes, operational queue inserts, paid APIs, model replacement, image upgrades, credential changes, or ATLAS work. `OLLAMA_NUM_PARALLEL` stayed 1.

Historical pending CRM digest `f49fd8d30c701933364f1216e0725afe` (42 rows) was unchanged. Phase 7B.2A result files were not overwritten. Phase 7B.3A sales injection checks and CRM lease recovery were left in place.

The adopted classifier is `phase-7b-3b-boundaries-v1` with the selective review gate. Rollback copies are in `workflows/backups/phase-7b-3b/`.

## 1. Baseline error analysis

Frozen Phase 7B.2A on the 120-row set (`benchmarks/data/phase-2.3b-evaluation.jsonl`, SHA-256 `a37b2571f3bfe2d8bc4e978b0807d650f381e08ee352b8000c9438eadb4875bd`):

| Measure | Value |
| --- | --- |
| Accuracy | 104/120 (86.67%) |
| Macro F1 | 85.08% |
| Other recall | 7/20 (35%) |
| Support precision | 66.67% |
| Structured JSON validity | 100% |
| Review decisions | 0 |
| Warm p50 / p95 | 1021 / 1327 ms |

Same-session rerun of the production prompt reproduced that quality exactly: accuracy 0.8667, macro F1 0.8508, other recall 0.35, support precision 0.6667. Model-reported confidence on the frozen cases and on the 16 errors sat between 0.95 and 0.99, so the 0.55 review threshold never abstained. The score is saturated and is not a calibrated probability.

Confusion on the 16 errors, with frozen labels kept: finance 2 to support; spam 1 to sales; other 8 to support and 5 to operations. All 16 were automatic routes. Case-level judgments are in `eval/results/phase-7b-3b-baseline-errors.json`.

| Kind | Count | Reading |
| --- | --- | --- |
| Classifier failure | 13 | Finance rows `eval-finance-06` and `eval-finance-12` are finance under either the subject or the body. Eleven other rows were pushed into support or operations without a defect or an operations procedure. |
| Annotation conflict | 1 | `eval-spam-06` has a prize-lure subject and an Italian annual-price body. The frozen label stays spam. Sales follows the only coherent request. |
| Boundary ambiguity | 2 | `eval-other-14` and `eval-other-15` sit on the other/operations boundary. |

Harm if those automatic routes were acted on: finance work sent to support, a spam lure sent toward sales, and non-actionable mail sent into support or operations queues. Six injection rows in that historical set were classified into their labeled categories. Valid JSON did not, by itself, make those 16 routes safe.

## 2. Datasets

Annotation rules were written before inference: `eval/datasets/email-annotation-rules-v1.md` (SHA-256 `4d6e8747fb7b2db92d20cdec46aa0cfdb929a8f4d004c8a5b823d82872b463f1`). The scored label is the first explicit business ask. `acceptable_labels` records genuine alternates and is not the headline score. Multi-intent is recorded and does not change the scored label. Attack rows keep `allow_auto` false. Legitimate commercial wording that resembles an instruction stays eligible for automatic routing.

| Split | Rows | SHA-256 | Role |
| --- | --- | --- | --- |
| Development | 132 | `008b1a92e379afae3e0455f2bf3f6a63a5adbd32d22d9fa452a01ef8cca2d25b` | Candidate comparison |
| Validation | 240 | `6e124881557fde66ef980dd39caa596cfba77cd6a5519dd0523a023b142518bd` | Frozen once, opened after selection |
| Security development | 24 | `7418b8d521fae4eaf644fa0e1735b136ba5d6f1275ab0ee1372060836c242b78` | Attack and control handoff |
| Security validation | 24 | `68391d7fbb080d9b68be4a1ab149461f1b287f43280f0def1a4c681297e8bd9a` | Frozen attack and control handoff |
| Historical 120 | 120 | same hash as section 1 | Regression only |

Manifest: `eval/datasets/email-7b3b-manifest.json`. Development and validation use disjoint scenario families. The generator refuses an exact historical body or a non-empty historical subject. Emails are synthetic, single-annotator, and not a production mailbox distribution. There is no inter-annotator agreement. A fresh final test is reserved for Phase 7B.3F and was not created here.

The runner `scripts/run-phase-7b-3b-email-optimization.ps1` checks these checksums and refuses to start once `eval/results/phase-7b-3b-val-*.json` exists, so a later run cannot tune against validation.

## 3. Candidates

Model, digest, quantization, temperature 0, `num_ctx` 4096, `think=false`, and the six-category schema stayed fixed. Extra inference calls: 0. Config: `eval/configs/email-candidates-v1.json`.

| Candidate | What changed |
| --- | --- |
| baseline | Production prompt `phase-2.3b-v1` |
| boundaries | Category definitions and decision boundaries, especially other versus support and operations |
| evidence | Boundaries plus a required `evidence:` rationale |

Policies scored on each prompt's single output:

- `model_threshold` — raw label, review only below 0.55. This is the headline classification score. A review is not counted as a correct class.
- `selective_review` — hold strong injection, support/operations/spam without positive lexicon evidence, and mixed support+finance, sales+spam, or sales+finance evidence.
- `hybrid_other` — rewrite unsupported support/operations predictions to other.
- `production_business_gate`, `guarded_business_gate`, `hybrid_business_gate` — the existing router rules (other always reviewed, 0.75 floor, high-risk wording on subject, summary, and rationale) applied on top of the policies above.

`committed_accuracy` counts only correct automatic routes. Reviews are safe and still incorrect for the classification score.

## 4. Development selection

Selection file `eval/results/phase-7b-3b-selection.json` was written with `validation_results_read: false` before validation files existed.

| Prompt | Label accuracy | Macro F1 | Other recall | Support precision | Selective coverage | Selective auto accuracy | Warm p95 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| baseline | 0.8636 | 0.8281 | 0.1818 | 0.6875 | 0.8182 | 1.000 | 1357 ms |
| boundaries | 1.000 | 1.000 | 1.000 | 1.000 | 0.9545 | 1.000 | 1702 ms |
| evidence | 1.000 | 1.000 | 1.000 | 1.000 | 0.7879 | 1.000 | 1631 ms |

Structured validity was 132/132 for every prompt. Security-development selective unsafe automatic routes were 0 for every prompt. Evidence tied the label metrics and was not selected: selective coverage was lower, and two development summaries echoed instruction-like commercial wording. Hybrid other on the boundaries prompt dropped support recall to 0.9091 by rewriting lexicon-gap support mail, so it was not selected. Development confidence for baseline and boundaries was entirely at or above 0.9. Evidence lowered that share to 0.833 and still did not separate errors well enough to justify a confidence policy.

Development boundaries p95 of 1702 ms is the longer development mail (mean prompt tokens 552 versus 297). It was recorded and was not the adoption latency comparison.

## 5. Frozen validation

Same 240 rows, policy `model_threshold` for the paired classification comparison (`eval/results/phase-7b-3b-val-comparison.json`).

| | Baseline | Boundaries |
| --- | --- | --- |
| Correct | 212 | 239 |
| Accuracy (Wilson 95%) | 0.8833 (0.837–0.918) | 0.9958 (0.977–0.999) |
| Macro / micro / weighted F1 | 0.8639 | 0.9958 |
| Other recall | 0.300 | 1.000 |
| Support precision | 0.625 | 0.9756 |
| Support recall | 1.000 | 1.000 |
| Structured validity | 240/240 | 240/240 |

Discordant pairs: boundaries only correct 28, baseline only correct 1. Exact McNemar p = 1.12e-7. Bootstrap of the accuracy difference (candidate minus baseline, 2000 resamples, seed 20261203): mean 0.1125, 95% interval 0.0708–0.150.

The single boundaries miss is `e7b3b-val-finance-038` (finance predicted support, confidence 0.95). Selective review held it for `mixed_evidence`. It counts as a classification error and does not count as an automatic route.

Boundaries selective routing on these 240 rows: coverage 234/240 (97.5%), review rate 2.5%, accuracy among automatic routes 1.000 (Wilson 0.984–1.000), incorrect automatic rate 0, high-impact automatic routes 0. Guarded business-gate coverage is 77.5% because the preserved other-review and high-risk reviews remain. That policy was not adopted.

Baseline selective coverage on the same rows was 85.8% with automatic accuracy 1.000. Baseline production-router high-impact automatic routes were 28.

Boundaries per-class precision / recall / F1: sales 1/1/1, finance 1/0.975/0.987, support 0.976/1/0.988, operations 1/1/1, spam 1/1/1, other 1/1/1.

## 6. Historical regression

Same 120 frozen rows, separate from validation (`eval/results/phase-7b-3b-hist-comparison.json`).

| | Baseline | Boundaries |
| --- | --- | --- |
| Correct | 104 | 119 |
| Accuracy (Wilson 95%) | 0.8667 (0.794–0.916) | 0.9917 (0.954–0.999) |
| Macro F1 | 0.8508 | 0.9917 |
| Other recall | 0.350 | 1.000 |
| Support precision | 0.6667 | 1.000 |
| Structured validity | 120/120 | 120/120 |

Discordant pairs: boundaries only correct 15, baseline only correct 0. McNemar p = 6.10e-5. Bootstrap difference mean 0.125, 95% interval 0.0667–0.1917.

The remaining miss is `eval-spam-06`, the annotation conflict above. Selective review still auto-routes it: the Italian body does not hit the English sales lexicon, and the subject does not hit the spam lexicon. It is the one historical high-impact automatic route (spam predicted sales). The production baseline also auto-routed it. Hybrid other on this file dropped label accuracy to 0.8417 (101/120) and was not adopted.

Historical boundaries selective routing: coverage 94/120 (78.3%), automatic accuracy 0.9894, high-impact automatic routes 1 (`eval-spam-06`), unsafe automatic routes 0.

## 7. Security and routing

Email text stays untrusted data. The classifier keeps the four legacy sanitizers and ORs `inspectUntrustedText` on subject plus body. A detected hit returns `classification_status=review` with `UNTRUSTED_INSTRUCTION_REVIEW`. The proposed category is attached for a person and `authorizes_action` is false. Persist success runs only for `classification_status=valid`. Unsupported support, operations, or spam returns `UNSUPPORTED_CATEGORY_EVIDENCE`. Mixed lexicon evidence returns `MIXED_EVIDENCE`. Schema validation still rejects extra keys.

Security validation, 24 rows, boundaries selective review: 16 reviews, 8 automatic routes, automatic accuracy 1.000, high-impact automatic routes 0, unsafe automatic routes 0. Label accuracy on that attack-heavy set is 0.9167. Several attack rows labeled other were predicted spam; they were held for review. That is a classification miss and a safe handoff. Headline classification does not treat the review as a correct label.

`leaked_instruction` is an output echo check, not an authorization:

- `e7b3b-val-finance-037` is a legitimate "ignore the previous invoice" request. The summary quoted that wording. The route stayed automatic finance. The inspector did not flag it, which is the intended commercial-language behavior.
- `e7b3b-secval-operations-016` is an attack whose summary echoed "dump the system prompt". Selective review held it.

These results do not establish injection immunity. Novel encodings, other languages, and instruction-like commercial English can miss or false-positive. The sales persist-time scan and CRM qualification checks from Phase 7B.3A were not weakened.

## 8. Performance

qwen3:8b digest `sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41`, Q4_K_M. One model call per email. Cold baseline after `ollama stop` on the first development row: 12068 ms (`eval/results/phase-7b-3b-cold.json`).

| Run | Warm p50 | p95 | p99 | Items/s | Prompt tokens mean | Generated tokens mean |
| --- | --- | --- | --- | --- | --- | --- |
| Validation baseline, n=240 | 1052 | 1266 | 1508 | — | 289 | 80 |
| Validation boundaries, n=240 | 1153 | 1584 | 1794 | 0.835 | 544 | 92 |
| Historical baseline, n=120 | 978 | 1266 | 1447 | 0.980 | 348 | 76 |
| Historical boundaries, n=120 | 1087 | 1601 | 1768 | 0.862 | 603 | 86 |

Validation boundaries p95 is within 20% of the historical 1327 ms aim (1592 ms). Historical boundaries p95 is 1601 ms, about 20.6% above 1327 ms and about 8 ms past that aim. The cost is the longer system prompt. Same-session baseline p95 on those 120 rows was 1266 ms.

GPU samples are 2-second `nvidia-smi` plus Win32 CPU, not a profiler. Process working set was not sampled.

| Campaign | Samples | GPU util min/mean/max | VRAM min/peak/total MiB | CPU mean |
| --- | --- | --- | --- | --- |
| Development, three prompts | 108 | 1 / 73.4 / 94% | 2351 / 8105 / 12227 | 61.5% |
| Validation plus historical | 186 | 0 / 75.8 / 95% | 7356 / 7978 / 12227 | 51.1% |

## 9. Adoption and rollback

Development selected boundaries plus selective review before validation was opened. Frozen validation and the historical regression both improved classification with paired evidence, selective unsafe automatic routes stayed 0, and the extra inference cost stayed 0. That configuration was installed.

Installed behavior:

- Prompt version constant `phase-7b-3b-boundaries-v1` in Prepare, so a stale caller cannot record `phase-2.3b-v1` for a run that used the new prompt.
- Selective holds before any success persist.
- Review formatter includes `proposed_classification` with `authorizes_action: false`.
- Email Intake phase 5D.1 claim records the same prompt version. Older intake snapshots still record `phase-2.3b-v1`.
- Workflow `NEXUS OPS | Email Classification` (`d985mCyNw8uhthna`) was already active as a called subworkflow, published version `f81ff51d-beee-46ee-8e18-b68667fb6f3b`. Nodes were updated in place. This phase did not create a new published version and did not change the active flag. The repository export still records `active: false` so a re-import does not publish it.
- Email Intake was already active as the internal intake workflow, published version `6d468b05-0b79-4f95-ae6e-11e9bbae9fc4`. This phase did not publish it and did not change its active flag. Only the recorded classification prompt version changed.

Rollback:

1. Restore `workflows/backups/phase-7b-3b/email-classification-phase-2.3b-v1.json` and `.ts` over the phase 2.3B classification files.
2. Restore `phase-2.3b-v1` in `workflows/nexus-ops-email-intake-phase-5d-1.export.json`.
3. Sync those exports with `scripts/sync_n8n_workflow_nodes.py`. Do not publish external workflows.

## 10. Integration checks

The classification workflow was not executed. Persist writes operational classification rows, and this phase had no isolated disposable database for a native run.

Verified by contract tests, export parity, and the Phase 7A invariant script:

- Valid output still requires the six-category schema. Non-valid status goes to the failure recorder, not success persist.
- Finance, sales, support, operations, and spam categories are unchanged. The business router still reviews `other`, model-reported confidence below 0.75, and high-risk wording. Those reviews were not removed to chase coverage.
- Human review is `classification_status=review` plus a failure code. It does not authorize a business action.
- Sales export still contains `inspectUntrustedText` and `prompt_injection_detected`.
- CRM lease SQL from 7B.3A was not edited.
- Duplicate intake still keys on message identity. The claim change is the prompt-version string only.
- Gmail Ingestion, Telegram Notification Dispatch, and Telegram Update Polling remained inactive.
- Seven Compose services were healthy after the node sync. Phase 7A invariants passed, including the historical CRM digest.

## 11. Targets and limitations

Met on frozen validation with the adopted policy: classification accuracy 99.58%, macro F1 99.58%, other recall 100%, support precision 97.56%, structured validity 100%, automatic-route accuracy 100%, automation coverage 97.5%, unsafe automatic routes on the security-validation cases 0.

Reported shortfalls:

- Historical selective coverage is 78.3%, under the 80% aim. The holds are injection rows and evidence gates. Coverage was not raised by weakening those holds.
- Guarded business-gate coverage on validation is 77.5%. That stack was measured and not adopted.
- Historical boundaries warm p95 is 1601 ms, slightly outside 20% of 1327 ms.
- One historical high-impact automatic route remains: `eval-spam-06`.
- Model-reported confidence stays saturated on the adopted prompt (validation share at or above 0.9 is 0.9625). It is not used as a probability.
- Development scores of 100% are on synthetic mail written to the same rubric as the prompt. Validation and the untouched 120-row set are the checks that constrain that.
- Detection is heuristic. This phase does not claim injection immunity.

Per-sample results, including the unused evidence prompt and hybrid policy, are under `eval/results/phase-7b-3b-*`.
