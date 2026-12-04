# Phase 9F Showcase Implementation Plan

> **For agentic workers:** Implement Option 1 static showcase + Option 2 runbook. Do **not** create Cloudflare/GitHub Pages projects, change DNS, or publish without explicit owner authorization.

**Goal:** Ship a free-hostable interactive dashboard showcase that reuses the real dark-capable Operations Command Center against sanitized precomputed records, with disclosures and evidence links; retain supervised full-stack as optional.

**Architecture:** `VITE_SHOWCASE=1` Vite SPA + `/showcase-data` fixtures; Cloudflare Pages free preferred; no Pages Functions.

## Constraints

- No purchases; no public deploy; no external account changes without auth
- No operational stack exposure; no Docker Desktop/WSL restart; no ops mutations
- Preserve existing dashboard design and dark mode
- Do not invent “live” health for public infrastructure

---

### Task 1: Design + hosting verification

- [x] Spec `docs/superpowers/specs/2026-12-04-phase-9f-showcase-design.md`
- [x] Record CF Pages + GH Pages free limits from vendor docs
- [x] Update feasibility proposal status to approved Option 1+2

### Task 2: Sanitized fixture export

- [x] `scripts/export_phase_9f_showcase_fixtures.py` against greenfield loopback dashboard
- [x] Write `dashboard/public/showcase-data/**` + manifest
- [x] Sanitize PII-like fields; rewrite health to snapshot/not-live labels
- [x] Provenance metadata referencing Phase 9C / synthetic origins

### Task 3: Showcase mode in dashboard

- [x] `dashboard/src/showcase.ts` fixture client (GET only)
- [x] Wire `api()` + App session/login/footer/disclosure
- [x] Default dark theme when no stored preference in showcase
- [x] Disable mutating ActionPanel submissions in showcase
- [x] `public/_headers` + `_redirects` for SPA + security headers
- [x] Build script `npm run build:showcase`

### Task 4: Option 2 + docs

- [x] `docs/phase-9f-supervised-walkthrough.md`
- [x] `docs/phase-9f-public-showcase.md` (operator-facing)
- [x] Update exposure readiness + roadmap 9F section

### Task 5: Verification (local only)

- [x] `scripts/verify_phase_9f_showcase.py` — build, fixture integrity, disclosure strings, no secret patterns
- [x] Evidence under `eval/results/phase-9f-*`
- [ ] Stop and request authorization before public deploy
