# Performance evaluation

NEXUS OPS includes a structured evaluation program for classification quality, extraction quality, security behavior, system performance and commercial modeling assumptions.

## How to read results

| Layer | Meaning |
| --- | --- |
| Implemented functionality | Capabilities present in the frozen software |
| Measured performance | Latency, throughput and resource samples under documented workloads |
| Synthetic evaluation | Labeled holdouts and fixtures — not customer production mail |
| Verified controls | Privilege, parity, backup and recovery evidence |
| Modeled commercial outcomes | Illustrative calculator scenarios — not established customer ROI |

Primary narrative: [Technical evaluation](phase-7b-final-evaluation.md)  
Machine-readable scorecard: `eval/results/phase-7b-5-final-scorecard.json`  
Evidence map: [Evidence index](phase-7b-5-evidence-index.md)  
Limitations: [Limitations and future work](phase-7b-5-limitations-and-future-work.md)  
Commercial calculator: [Commercial impact](phase-7b-4-commercial-impact.md) · `eval/commercial/run_calculator.py`

## Headline measured results (synthetic / fixture conditions)

- Email holdout **n=120**: 100% label accuracy; 62.5% automatic routing coverage; 100% accuracy among 75 automatic routes; 37.5% human review.
- Invoice holdout scored **n=40**: 47.5% exact match; native-text 79.2% (n=24); scanned 0% (n=8).
- Invoice reconciliation matrix: **15/15** correct; **0** critical false accepts (separate fixture study).
- Sales holdout **n=60**: 45% strict exact match; 88.3% qualification and CRM decision accuracy.
- Support: 87.3% category / 100% priority on scored cases; critical recall 100%.
- Email warm latency: p50 1173 ms / p95 1327 ms (direct inference path).

Dataset provenance and denominators are mandatory when citing these figures.
