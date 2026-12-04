# Phase 9E.1 — Sanitized release update notes

Local packaging note only. **Not published.**

## Change summary

- Dashboard image remediates OpenSSL to Debian `3.5.10-1~deb13u1` (DSA-6682-1).
- Clears Trivy detections for CVE-2026-107494 and CVE-2026-124709 on the dashboard image.
- No business-feature changes. No operational stack mutation in this update package.

## Files

| Path | Change |
| --- | --- |
| `dashboard/Dockerfile` | Pin openssl / libssl3t64 / openssl-provider-legacy to 3.5.10 |
| `release/phase-9d-candidate/dashboard/Dockerfile` | Same |
| `release/phase-9b-candidate/dashboard/Dockerfile` | Same |
| `docs/phase-9e1-security-remediation.md` | Qualification evidence |
| `eval/results/phase-9e1-*` | CVE verification, Trivy scan, analysis |

## Rebuild instruction (isolated)

```powershell
docker build --network=host -t nexus-ops-9b-greenfield-dashboard:9e1 ./dashboard
docker compose --project-name nexus-ops-9b-greenfield --env-file .env.9b-greenfield -f compose.greenfield-9b.yaml --profile dashboard up -d --no-deps --force-recreate dashboard
```

## Verification pointers

- Before/after: 53 → 47 HIGH rows; OpenSSL CVEs cleared
- Security regression: `eval/results/phase-9e-security-results.json` (0 failed)
- Soak: still incomplete — see remediation doc resources list

## Explicit exclusions from this update

Secrets, `.env*`, operational volumes, public hosting, Phase 9F scope.
