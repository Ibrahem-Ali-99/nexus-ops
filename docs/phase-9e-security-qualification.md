# Phase 9E — Security qualification

Evidence for isolated `nexus-ops-9b-greenfield` only. Not a penetration-test certification. Not a claim of complete security immunity.

## Reproducible runner

```powershell
py -3 scripts/run_phase_9e_security.py
```

Artifacts:

| Artifact | Path |
| --- | --- |
| Machine-readable | `eval/results/phase-9e-security-results.json` |
| Findings matrix | `eval/results/phase-9e-security-findings.json` |
| Trivy analysis | `eval/results/phase-9e-trivy-analysis.json` |
| JUnit | `eval/results/phase-9e-security-junit.xml` |
| HTML | `eval/results/phase-9e-security-report.html` |

## Coverage exercised

- n8n native `n8n audit` CLI
- Dashboard authentication, origin binding, session cookie flags (`HttpOnly`, `SameSite=Strict`), login throttle
- Unauthorized action / approval attempts (read-only operator → 403)
- API input validation / injection-shaped query parameters (facts table survived)
- Cross-record approval isolation
- Database privilege boundary (n8n role cannot `DROP SCHEMA nexus_reporting`)
- Network exposure (greenfield publishes loopback only)
- Secret isolation from git (`.env.9b-greenfield`, `.dashboard-local-9b`)
- Malicious attachment surface via `N8N_RESTRICT_FILE_ACCESS_TO`
- Prompt-injection boundary referenced to prior eval artifacts (live model re-run deferred under GPU contention)
- EspoCRM unauthenticated API boundary
- Phase 9D CI tree/npm/pip/Trivy evidence reused and classified

## Dependency / container findings

| ID | Severity | Applicability | Exploitability | Remediation | Residual risk | Status |
| --- | --- | --- | --- | --- | --- | --- |
| NPM | none | dashboard npm | n/a | none | Low | resolved (0 vulns) |
| PIP-SKIP | info | dashboard requirements | unknown until scanned | install `pip-audit` in CI | Scanner gap | open_gap |
| CVE-2026-107494 | HIGH→cleared | OpenSSL 3.5.9 → **3.5.10** (9E.1) | QUIC DoS; remediated | DSA-6682-1 package pin | Cleared from post-9E.1 Trivy | remediated |
| CVE-2026-124709 | HIGH→cleared | same | QUIC DoS; remediated | same | Cleared | remediated |
| Other unique Trivy HIGHs | HIGH | see analysis JSON (47 rows / 11 CVEs after 9E.1) | mostly not applicable in loopback HTTP deploy | base image refresh | Residual libraries in layers | classified per CVE |
| RATE-LIMIT-READINESS | medium | customer-accessible HTTP | login throttle only | edge rate limits / WAF | Showcase blocker | open_gap |

Critical tree secrets: none in Phase 9D/9E CI tree scan. See also `docs/phase-9e1-security-remediation.md`.

## Runtime result (post-9E.1 regression)

- Cases: 21 total, 0 failed, 1 skipped (`pip_audit` absent locally)
- Operational volumes preserved before/after
- Trivy applicable customer-exposure blockers: **none** (OpenSSL pair cleared)
- Claims explicitly false: penetration-test certification; complete security immunity; invented green security report

## Unresolved for customer exposure

1. General API rate limiting incomplete
2. HTTPS edge / restricted showcase controls not provisioned
3. Four-hour soak incomplete (deferred; see 9E.1 remediation doc)
4. `pip-audit` not installed locally (CI advisory path)
5. Residual OS HIGH packages (classified; not suppressed)