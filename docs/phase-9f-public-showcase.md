# Phase 9F — Public interactive showcase

**Status:** Closed — permanent Cloudflare Pages free-tier hosting.  
**Final URL:** https://nexus-ops-xf9.pages.dev  
**Fallback (retained):** https://nexus-ops.hurricane-velociraptor.workers.dev  
**Companion design:** [showcase design](superpowers/specs/2026-12-04-phase-9f-showcase-design.md) · [plan](superpowers/plans/2026-12-04-phase-9f-showcase.md) · [ownership](phase-9f-cloudflare-ownership.md)  
**Option 2:** [Supervised walkthrough](phase-9f-supervised-walkthrough.md)

The bare `nexus-ops.pages.dev` hostname is assigned to a different site. Hurricane Velociraptor owns the `nexus-ops` Pages project, which serves **`nexus-ops-xf9.pages.dev`** via static Direct Upload on the free tier.

## What it is

A **static** build of the real Operations Command Center (`dashboard/`) with `VITE_SHOWCASE=1`. The UI reuses the same React pages (overview, inbox, finance, sales, support, review, monitoring, audit), dark mode, filters, record detail, traces, approval history, and analytics panels. API calls resolve to **sanitized precomputed JSON** under `dashboard/public/showcase-data/`.

The hosted app is read-only. Monitoring and approval history show the captured sample. Trace timelines and section filters are limited to captured events. Live AI execution, the four-hour reliability soak, and full-stack disaster recovery remain outside this public verification.

## Hosting choice (free tier, verified 2026-12-04)

| Provider | Free limits (summary) | Decision |
| --- | --- | --- |
| **Cloudflare Pages** | 500 builds/mo, 20k files, 25 MiB/file, no Pages Functions used | **Preferred** |
| GitHub Pages | 1 GB site, ~100 GB bandwidth soft; terms discourage commercial SaaS hosting | Fallback only |

## Build (local)

```powershell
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

## Closure evidence

On 5 December 2026 (Africa/Cairo), production deployment `d6475c5d-27d5-47e3-a789-12677c9c9927` passed 32 of 32 browser checks. The desktop and emulated iPhone 13 home pages reached Playwright network idle in 1.18 s and 1.12 s. Direct desktop routes took 0.81–0.94 s. The test observed 106 browser requests and found zero private, external, or write requests. The repository, Actions and acceptance links each returned HTTP 200 separately.

The 23 local checks passed. The fixture and source scan covered 508 files, and the static build scan covered 509 files, each with zero hard findings. All 507 directly served production files matched the scanned local build byte for byte. The original Worker returned HTTP 200.

The curated GitHub release was checked as a complete 1,170-file tree before publication. The working snapshot uses placeholders for the historical mailbox, provider references, workstation paths and host inventory flagged during review. The remaining scan matches were public package contacts, example addresses, and container or loopback references for self-hosted installation. The repository security scan found zero critical matches. Historical test outcomes and timestamps are preserved. Earlier public commits remain in history.

- [Public browser verification and timings](../eval/results/phase-9f-public-verification.json)
- [Desktop overview](../eval/results/phase-9f-public-screenshots/desktop-overview.png) and [mobile overview](../eval/results/phase-9f-public-screenshots/mobile-overview.png)
- [Captured execution trace](../eval/results/phase-9f-public-screenshots/desktop-execution-trace.png) and [approval evidence](../eval/results/phase-9f-public-screenshots/desktop-approval-detail.png)
- [Local build verification](../eval/results/phase-9f-showcase-verification.json) and [fixture sanitization](../eval/results/phase-9f-sanitization-scan.json)
