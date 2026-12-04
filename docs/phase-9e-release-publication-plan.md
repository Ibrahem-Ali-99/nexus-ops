# Phase 9E / 9E.1 — Release Publication Plan

**Checkpoint:** Publication authorized 2026-12-04. Public `main` updated via **forward commits only** (no force-push). GitHub-hosted CI Verify and Linux IQ required after push.

## Context

- Private working tree has no `origin` remote.
- Public repository [Ibrahem-Ali-99/nexus-ops](https://github.com/Ibrahem-Ali-99/nexus-ops) is a curated snapshot.
- Include Phase 9E/9E.1 remediation evidence, reliability preflight, recovery runners, and OpenSSL 3.5.10 dashboard pin.

## Disclosures (must remain visible)

- Not production-ready
- Sustained four-hour reliability: **incomplete**
- Full-stack disposable DR: **incomplete**
- Residual Trivy HIGH findings retained and classified (47 rows documented post-9E.1)
- OpenSSL CVE-2026-107494 / CVE-2026-124709 cleared via package pin

## Procedure

1. `py -3 scripts/ci/run_security_checks.py`
2. `py -3 scripts/package_phase_9d_release.py` (includes phase-9e* / phase-9e1* evidence)
3. Confirm `personal_mail_remaining_in_candidate` empty
4. Clone public repo shallow; replace tree with candidate; forward commit; `git push origin HEAD:main`
5. Wait for CI Verify + CI Linux IQ; confirm OpenSSL CVE assertion step passes
6. Record run URLs; stop before Phase 9F implementation
