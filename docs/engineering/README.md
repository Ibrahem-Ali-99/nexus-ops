# Engineering reference

Selected evaluation and limitations documents for NEXUS OPS. Day-to-day product documentation starts at [Documentation index](../README.md).

## Recommended reading

1. [Technical evaluation](../phase-7b-final-evaluation.md)
2. [Backup and recovery](../backup-and-recovery.md)
3. [Limitations and future work](../phase-7b-5-limitations-and-future-work.md)
4. [Evidence index](../phase-7b-5-evidence-index.md)
5. [Commercial impact](../phase-7b-4-commercial-impact.md)

## Evaluation artifacts

Evaluation datasets and results live under `eval/` and must keep methodological disclosures (synthetic provenance, denominators, confidence intervals).

## Release packaging

- Proposed public release structure: `release/proposed-public/STRUCTURE.md`
- Sanitized export copies (personal mailboxes replaced): `release/sanitized-exports/`
- Packaging script: `scripts/package-public-release.py`
- Do **not** import sanitized exports into the operational n8n instance without a deliberate, reviewed migration plan

Historical private milestone reports and incident working notes may exist only in the private engineering archive and are not required to operate a clean product release.
