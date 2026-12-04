# Phase 9E / 9E.1 — Customer exposure readiness

Defines a **restricted customer-accessible showcase** security profile. This phase does **not** implement public hosting.

## Distinction

| Posture | Status after 9E.1 |
| --- | --- |
| Controlled localhost / closed live gate | Previously accepted under prior phases; greenfield IQ/acceptance evidence stands |
| Restricted showcase (outsider access, synthetic only) | **Static Option 1 showcase ready for authorize-to-publish** (precomputed fixtures; no live API). Live-API restricted showcase still **not ready** — blockers below |
| Broader production | **Not ready** — see also `docs/security-deployment-checklist.md` posture C |

## Restricted showcase profile (requirements)

| Control | Requirement |
| --- | --- |
| HTTPS | Terminating reverse proxy with modern TLS; dashboard image OpenSSL now ≥ 3.5.10 |
| Authentication | Strong operator auth; no anonymous workflow/editor exposure; session cookies `Secure`+`HttpOnly`+`SameSite` |
| Resource quotas | Per-tenant CPU/RAM/GPU caps; `OLLAMA_NUM_PARALLEL=1` retained |
| Rate limiting | Edge rate limits on login, webhooks, and APIs (beyond current 2s dashboard throttle) |
| Data isolation | Synthetic records only; no live customer mailboxes; separate DB/volumes from operational `nexus-ops` |
| Automatic cleanup | TTL purge of showcase submissions and CRM fixtures |
| Restricted integrations | Gmail/Telegram/payment publishers remain inactive |
| Abuse prevention | Attachment size/type limits; file access jail; prompt-injection review queues remain mandatory |
| Network | No raw Docker publishes to `0.0.0.0`; allowlisted ingress only |
| Backups | Showcase backup schedule + encryption-key escrow distinct from ops |

## Phase 9F static showcase profile (distinct)

Phase 9F Option 1 publishes a **static SPA + sanitized JSON fixtures** only (`docs/phase-9f-public-showcase.md`). It does not expose FastAPI, Postgres, n8n, or Ollama. Live-API blockers below **do not block** that static surface once owner authorizes free hosting. They **do** block any outsider-reachable live dashboard/API.

## Blockers for restricted live-API customer access

1. ~~OpenSSL HIGH CVEs in dashboard image~~ — **cleared in 9E.1** (`3.5.10-1~deb13u1`; CVE-2026-107494 / CVE-2026-124709 absent from post-remediation Trivy).
2. **API rate limiting** incomplete for abuse resistance.
3. **Four-hour sustained reliability** not completed on this host (free RAM &lt; 4 GiB); status remains incomplete.
4. **Full-stack DR** (CRM + n8n decrypt + dashboard on disposable network) not repeated under current RAM; postgres-only greenfield restore measured in 9E.
5. **Public/HTTPS edge for live API** not provisioned (static Pages HTTPS is separate and still requires deploy authorization).
6. **Residual OS HIGH packages** (util-linux, sqlite, libacl, …) remain in image layers — classified; not suppressed; not current applicable blockers for loopback FastAPI path.

## Blockers for broader production (additional)

- External channel activation / OAuth scope confirmation
- Multi-operator RBAC / SSO
- Off-host backup custody and failover
- Production SLO/monitoring ownership
- Financial/support human-review staffing and process
- Vendor image advisory acceptances beyond localhost

## Non-claims

- Not publicly hosted in Phase 9E / 9E.1
- Not unrestricted production ready
- Not injection-immune
- Not a substitute for financial or legal controls
