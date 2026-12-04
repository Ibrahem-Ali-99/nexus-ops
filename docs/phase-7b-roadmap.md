# Phase 7B execution roadmap

Phase 7A remains closed for localhost demonstration. Production restrictions in [Phase 7A.3 completion](phase-7a-completion.md) still apply.

## 7B.1 — Foundation (this phase)

Catalog existing assets, write the methodology, add runners and schemas, smoke-test the framework only. No full model campaign.

## 7B.2A — Email classification reproducibility rerun (complete)

Measured 2026-12-03. Same 120-row freeze; quality matched 2026-11-28 exactly (Qwen3 accuracy 0.8667, macro F1 0.8508). Evidence: [Phase 7B.2A email benchmark](phase-7b-2a-email-benchmark.md). Classifier left unchanged during 7B.2B.

## 7B.2B — Invoice fixture campaign (complete)

Measured 2026-12-03 on Phase 4 regression PDFs (not an independent vendor set). Extraction document-exact 14/21; synthetic reconciliation 15/15 with 0 critical false accepts. Evidence: [Phase 7B.2B invoice benchmark](phase-7b-2b-invoice-benchmark.md). Do not optimize extractors yet.

## 7B.2C — Sales and support intelligence (complete)

Independent synthetic evaluation of existing sales extraction, support extraction/priority, SLA math, and isolated CRM mapping. Email classifier and invoice extractor remain frozen. Evidence: [Phase 7B.2C sales/support benchmark](phase-7b-2c-sales-support-benchmark.md). The sales-eval-094 injection bypass remains a release-blocking finding.

## 7B.2D — System performance, concurrency, and reliability (complete)

Isolated synthetic load using a disposable PostgreSQL database and direct Ollama. Native n8n workflows were not executed. Evidence: [Phase 7B.2D system benchmark](phase-7b-2d-system-benchmark.md). Do not optimize prompts. Stop before commercial ROI.

## 7B.3A — Critical security and reliability remediation (complete)

Sales prompt-injection defense-in-depth and CRM lease reclaim/recovery. Frozen 7B.2 datasets and reports were not overwritten. Evidence: [Phase 7B.3A security and reliability remediation](phase-7b-3a-security-reliability-remediation.md).

## 7B.3B — Evidence-driven email intelligence optimization (complete)

Measured 2026-12-03. Adopted `phase-7b-3b-boundaries-v1` with selective review on the inactive email classifier. qwen3:8b was not replaced. The 120-row benchmark remains a historical regression set. A fresh final test is reserved for 7B.3F. Evidence: [Phase 7B.3B email optimization](phase-7b-3b-email-optimization.md). Invoice, sales extraction, and support priority optimization were not started.

## 7B.3C — Evidence-driven invoice intelligence optimization (complete)

Measured 2026-12-03. Measured production pdf.js extraction versus 7B.2B OCR-only legacy; built frozen dev/val invoice datasets; evaluated `phase-7b-3c-boundaries-v1` against production `phase-4d-1-v2-split-header-lines`. Boundaries improved historical exact match to 20/21 but did not clear adversarial validation safety — **production prompt not changed**. Evidence: [Phase 7B.3C invoice optimization](phase-7b-3c-invoice-optimization.md). Fresh final invoice test remains reserved for 7B.3F.

## 7B.3D — Sales and support evaluation (complete)

Evidence-driven sales/support evaluation without production adoption. Evidence: [Phase 7B.3D sales/support optimization](phase-7b-3d-sales-support-optimization.md).

## 7B.3E / 7B.3E.1 — Integration and freeze (complete)

Integration harness, performance evidence, invoice parity closure, incident recovery, and final integration sign-off. Production implementation frozen at `6f2e103`.

## 7B.3F — Bounded final validation (complete)

Fresh synthetic holdout campaign on accepted production configs. Evidence: [Phase 7B.3F final validation](phase-7b-3f-final-validation.md). Parent commit `7e4acae`.

## 7B.4 — Commercial impact and ROI assessment (complete)

Standalone commercial calculator, illustrative scenarios, measured-evidence pack, time-study protocol, and documentation only. No infrastructure, workflow, model, or inference changes. Evidence: [Phase 7B.4 commercial impact](phase-7b-4-commercial-impact.md). Illustrative ROI is not proven customer ROI; operator time study not conducted.

## 7B.5 — Final technical evaluation and product assessment (complete)

Documentation-only consolidation of Phase 7B evidence under implementation freeze. Final report, scorecard, evidence index, executive summary, and limitations register. No new measurements or production changes. Evidence: [Phase 7B final evaluation](phase-7b-final-evaluation.md). Stop before Phase 7C and portfolio publication.

Stop each phase if the live gate, unpublished workflows, or historical CRM digest would change.
