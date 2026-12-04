# Phase 9F — Public interactive showcase

**Status:** Closed — permanent Cloudflare Pages free-tier hosting.  
**Final URL:** https://nexus-ops-xf9.pages.dev  
**Fallback (retained):** https://nexus-ops.hurricane-velociraptor.workers.dev  
**Companion design:** [showcase design](superpowers/specs/2026-12-04-phase-9f-showcase-design.md) · [plan](superpowers/plans/2026-12-04-phase-9f-showcase.md) · [ownership](phase-9f-cloudflare-ownership.md)  
**Option 2:** [Supervised walkthrough](phase-9f-supervised-walkthrough.md)

> `nexus-ops.pages.dev` is not available (name conflict on Cloudflare’s shared `pages.dev` zone). Project `nexus-ops` is served at **`nexus-ops-xf9.pages.dev`** under free Cloudflare Pages. No paid plan or custom domain.

## What it is

A **static** build of the real Operations Command Center (`dashboard/`) with `VITE_SHOWCASE=1`. The UI reuses the same React pages (overview, inbox, finance, sales, support, review, monitoring, audit), dark mode, filters, record detail, traces, approval history, and analytics panels. API calls resolve to **sanitized precomputed JSON** under `dashboard/public/showcase-data/`.

## What it is not

- Not a live AI / n8n / Ollama environment
- Not connected to operational `nexus-ops` or greenfield containers when hosted
- Not a write-capable operator console
- Not production readiness

## Hosting choice (free tier, verified 2026-12-04)

| Provider | Free limits (summary) | Decision |
| --- | --- | --- |
| **Cloudflare Pages** | 500 builds/mo, 20k files, 25 MiB/file, no Pages Functions used | **Preferred** |
| GitHub Pages | 1 GB site, ~100 GB bandwidth soft; terms discourage commercial SaaS hosting | Fallback only |

**Do not create a Cloudflare account, enable Pages, change DNS, or publish until explicitly authorized.**

## Build (local)

```powershell
py -3 scripts/export_phase_9f_showcase_fixtures.py   # requires greenfield dashboard on loopback
cd dashboard
npm run build:showcase
py -3 ../scripts/verify_phase_9f_showcase.py
```

Output: `dashboard/dist/` suitable for static hosting. SPA fallback via `public/_redirects`. Security headers via `public/_headers`.

## Disclosure & evidence links

The showcase banner and fixture `meta.json` state that records are precomputed/sanitized and that live AI workflows do not run. Links point at public GitHub, Actions, and Phase 9C acceptance documentation.

## Security notes

- No backend, cookies, operator passwords, or database in the published tree
- Mutations rejected in the fixture client
- Health endpoints rewritten to `not_probed` snapshot labels
- Export sanitizes emails, paths, IPs, and credential-like strings
- Local stacks remain loopback-only

## Authorization gate

Before any public URL exists, owner must authorize:

1. External account use (Cloudflare Pages project and/or GitHub Pages enablement)
2. Target project name / subdomain
3. Confirmation that fixture pack in the deploy commit is the intended corpus
