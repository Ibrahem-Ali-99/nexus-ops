# Phase 9E.1 — Security Remediation and Exposure Qualification

Clears Phase 9E OpenSSL customer-exposure blockers without suppressing Trivy findings. Four-hour soak remains **incomplete** (deferred).

## Authoritative CVE verification

| CVE | Vendor severity | Trivy severity | Affects installed? | Fixed version |
| --- | --- | --- | --- | --- |
| CVE-2026-107494 | Low (OpenSSL advisory 2026-11-24) | HIGH | Yes — OpenSSL **3.5.9** in trixie image | **3.5.10** / Debian `3.5.10-1~deb13u1` (DSA-6682-1) |
| CVE-2026-124709 | Low (OpenSSL advisory 2026-11-17) | HIGH | Yes — same packages | same |

Both are **QUIC-stack DoS** issues. OpenSSL 3.0 is unaffected; Debian bookworm OpenSSL 3.0 is not in scope. Exploit requires OpenSSL QUIC peer/server behaviour. Dashboard serves TCP HTTP via uvicorn; customer TLS is intended at a reverse proxy. Remediaton still applied because packages were vulnerable and Trivy correctly flagged them.

Evidence: `eval/results/phase-9e1-cve-verification.json`.

## Remediation (smallest change)

Pinned Debian security packages in `dashboard/Dockerfile` (mirrored to phase-9b/9d release candidates):

- `libssl3t64=3.5.10-1~deb13u1`
- `openssl=3.5.10-1~deb13u1`
- `openssl-provider-legacy=3.5.10-1~deb13u1`

Built isolated image `nexus-ops-9b-greenfield-dashboard:9e1` and recreated only the greenfield dashboard container. Operational `nexus-ops` dashboard image was not mutated.

## Before / after Trivy (dashboard image)

| Metric | Phase 9E (before) | Phase 9E.1 (after) |
| --- | --- | --- |
| HIGH finding rows | 53 | 47 |
| CRITICAL | 0 | 0 |
| Unique CVEs | 13 | 11 |
| CVE-2026-107494 | present | **cleared** |
| CVE-2026-124709 | present | **cleared** |

Artifacts: `eval/results/phase-9e1-trivy-dashboard.json`, `phase-9e1-trivy-analysis.json`.

## Residual HIGH findings (not suppressed)

| Class | CVEs | Status |
| --- | --- | --- |
| Not exploitable in deployed loopback/non-root dashboard | util-linux ×4, ncurses, systemd/udev, perl-base | residual OS layers |
| Conditional | sqlite3 ×3, libacl | keep controls; upgrade when Debian fixes land |
| Applicable customer-exposure CVE blockers from Trivy | none | OpenSSL pair cleared |

## Regression

- Greenfield dashboard `/healthz` → ready after recreate
- `py -3 scripts/run_phase_9e_security.py` → 21 cases, 0 failed, 1 skipped (`pip_audit` absent)
- Ops volumes unchanged; `customer_exposure_blockers` from Trivy applicable set → `[]`
- `security_report_green` remains **false** (residual HIGHs + showcase gaps; no invented green report)

## Restricted customer-exposure profile (reassessment)

| Control | Status after 9E.1 |
| --- | --- |
| In-image OpenSSL QUIC CVEs | **Cleared** (3.5.10) |
| HTTPS edge / reverse proxy | Still required before outsider access |
| API rate limiting beyond login throttle | Still open |
| Synthetic data + inactive publishers | Still required |
| Four-hour sustained reliability | **Incomplete** (deferred) |

## Four-hour soak (deferred)

`sustained_reliability_qualification: incomplete` preserved from Phase 9E.

Resources required to finish:

1. Host free RAM ≥ **4.0 GiB** with greenfield + operational stacks resident
2. No Restarting/unhealthy **core** containers on nexus-ops / atlas / titan / forge during the window
3. Run `py -3 scripts/run_phase_9e_reliability.py --hours 4` after gates clear

## Non-claims

Not a penetration-test certification. Not security immunity. Not production launch. Not public publish.

## Recommended next action

Locally package/publish the sanitized release update when authorized; otherwise proceed to Phase 9F only after owner authorization. Keep soak deferred until RAM headroom exists.
