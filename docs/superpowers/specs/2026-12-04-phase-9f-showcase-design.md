# Phase 9F — Public Interactive Showcase (Design)

**Status:** Approved (Option 1 + Option 2)  
**Date:** 2026-12-04  
**Baseline:** Phase 9E/9E.1 published; OpenSSL dashboard blockers cleared; soak/DR incompleteness unchanged

## Decisions (locked)

1. **Prioritize Option 1:** free, publicly accessible **interactive** Operations Command Center using the **real dashboard UI** (including dark mode), not a marketing landing page.
2. **Data model:** precomputed, sanitized business records exported from verified greenfield workflows (Phase 9C acceptance corpus and related synthetic evidence). **No live AI / n8n / Ollama execution** in the public environment.
3. **Option 2 retained** as an optional supervised full-stack walkthrough on the existing workstation only; never expose the local stack publicly; subject to resource availability and separate security approval per session.
4. **Defer Option 3** (dedicated GPU hosting) until commercially justified and separately authorized.
5. **No purchases.** No operational infrastructure mutation. **Stop before public deployment or external account changes** — request explicit authorization first.
6. Hosting provider selection must cite **current free-tier limits**; prefer the free plan that fits static SPA hosting without paid add-ons.

## Architecture

```
┌──────────────────────────────────────────────────────────┐
│ Static host (Cloudflare Pages free preferred)            │
│  HTTPS + CDN + security headers                          │
│                                                          │
│  Vite-built dashboard (VITE_SHOWCASE=1)                  │
│    └── same React components (main/workspace/monitoring) │
│    └── api() → showcase fixture client (GET only)        │
│    └── /showcase-data/*.json (sanitized precomputed)     │
└──────────────────────────────────────────────────────────┘
         ▲ export (offline) ▲
         │                  │
   greenfield dashboard APIs (loopback) → sanitize → commit fixtures
```

### Option 1 surface

| Capability | Behavior |
| --- | --- |
| Navigation / filters / record inspection | Same UI routes; reads fixtures |
| Execution traces / approvals / analytics | Served from precomputed monitoring + workspace events |
| Mutations (approve, sign-in password, etc.) | Disabled; clear read-only errors |
| Disclosure | Persistent banner + footer evidence links |
| Health / services | Snapshot labels only — must not imply a live public stack |

### Option 2 surface

Operator-mediated session against disposable/greenfield resources on loopback (screen share or supervised local access). Documented in `docs/phase-9f-supervised-walkthrough.md`. No public ports, no free tunnels without a separate security approval.

## Free hosting limits (verified 2026-12-04)

### Cloudflare Pages (Free) — **preferred**

| Limit | Value |
| --- | --- |
| Builds / month | 500 |
| Concurrent builds | 1 |
| Files / site | 20,000 |
| Max asset size | 25 MiB |
| Custom domains | 100 / project |
| Static bandwidth | Unlimited for static assets on the free Pages plan (Functions/Workers request quotas apply only if Functions are used — **this showcase uses none**) |
| Cost | $0 within free plan |

Source: [Cloudflare Pages limits](https://developers.cloudflare.com/pages/platform/limits/).

### GitHub Pages — fallback only

| Limit | Value |
| --- | --- |
| Published site size | ≤ 1 GB soft / recommended |
| Bandwidth | ~100 GB / month soft |
| Builds | ~10 / hour soft (Actions workflows differ) |
| Terms | **Not** intended as free hosting for commercial SaaS / transaction sites |

Source: [GitHub Pages limits](https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits).

**Selection:** Prefer **Cloudflare Pages free** for unlimited static bandwidth and clearer free static hosting. GitHub Pages remains a documented fallback for a pure open-source portfolio mirror if CF account creation is declined. Neither path purchases services. **Creating a Cloudflare (or enabling Pages) account requires owner authorization before any external change.**

## Security controls (public static profile)

- No backend, no cookies, no operator password, no DB, no credentials in the published tree.
- Read-only fixture client; POST/DELETE rejected in the browser.
- CSP / referrer / frame / XSS protection headers via Pages `_headers`.
- Sanitize export: no mailbox addresses, no local hostnames/IPs/paths, no credential IDs, no operational compose project names as live endpoints.
- Prominent disclosure: precomputed records; no live AI workflows.
- Links only to public GitHub / Actions / acceptance docs — never to private lab URLs.
- Local stack remains loopback-only.

## Non-goals

- Public full-stack or GPU inference
- Enabling write actions on the public site
- Claiming production readiness, soak completion, or unrestricted customer exposure readiness for a live API
- Purchases, Docker Desktop/WSL restarts, operational mutations

## Exit criteria (implementation + verification)

- [ ] Design + hosting-limit record committed in docs
- [ ] Sanitized fixture pack generated from greenfield-verified records
- [ ] Showcase build reuses real dashboard components; dark mode preserved
- [ ] Navigation, filters, detail, traces, approval history, analytics usable against fixtures
- [ ] Disclosure + GitHub / CI / acceptance links present
- [ ] Local static verification (build + smoke) passes
- [ ] Option 2 supervised runbook written
- [ ] **Authorization requested** before any public deploy or external account change
