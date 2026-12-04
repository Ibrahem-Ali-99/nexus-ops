# Phase 9F — Cloudflare showcase ownership and maintenance

**Scope:** Free-tier public static Operations Command Center showcase only.  
**Not in scope:** Operational `nexus-ops` stack, greenfield compose, paid Cloudflare plans, custom domains.

## Ownership

| Item | Owner |
| --- | --- |
| Cloudflare account (claimed preview → permanent free) | Repository owner / release operator |
| Worker `nexus-ops` (workers.dev fallback) | Same |
| Pages project `nexus-ops` (preferred `*.pages.dev`) | Same when created |
| Fixture corpus + showcase build | NEXUS OPS maintainers via this repo |
| Secrets / API tokens for deploy | Operator password manager — never commit |

## Account (verified 2026-12-04)

| Field | Value |
| --- | --- |
| Account name | Hurricane Velociraptor |
| Account ID | `04447fd9be4f7b72b1fdc924da42c64f` |
| Auth check | `npx wrangler whoami` (OAuth; pages + workers write) |
| Pages project | `nexus-ops` |
| Pages production domain | `nexus-ops-xf9.pages.dev` |
| Note | Bare `nexus-ops.pages.dev` is unavailable (shared-zone name conflict; not our deployment) |

## Canonical surfaces

| Surface | Role |
| --- | --- |
| **Final / preferred** | `https://nexus-ops-xf9.pages.dev` (Cloudflare Pages free; `_headers` + `_redirects`) |
| Fallback retained | `https://nexus-ops.hurricane-velociraptor.workers.dev` (Workers Static Assets) |
| Source of truth | Public GitHub [Ibrahem-Ali-99/nexus-ops](https://github.com/Ibrahem-Ali-99/nexus-ops) curated `main` |

The public site serves **precomputed sanitized fixtures**. It must never point at personal loopback ports, operator passwords, or live n8n/Ollama/Postgres.

## Build

```powershell
cd dashboard
npm run build:showcase
```

Output: `dashboard/dist/` (Vite showcase mode, `VITE_SHOWCASE=1`).

Refresh fixtures only from greenfield loopback when intentionally updating the corpus:

```powershell
py -3 scripts/export_phase_9f_showcase_fixtures.py
py -3 scripts/scan_phase_9f_showcase_sanitization.py
py -3 scripts/verify_phase_9f_showcase.py
```

## Deploy — Cloudflare Pages (preferred)

Prerequisites: `npx wrangler login` (or `CLOUDFLARE_API_TOKEN` with Pages edit) on a free account.

```powershell
cd dashboard
npm run build:showcase
# Keep _redirects for Pages SPA routing; deploy to production branch
npx wrangler pages deploy dist --project-name=nexus-ops --branch=main --commit-dirty=true
```

Production URL: `https://nexus-ops-xf9.pages.dev` (project already created). Use `--branch=main` so the deployment is **Production**, not Preview.

## Deploy — Workers Static Assets (fallback)

```powershell
cd dashboard
npm run build:showcase
Remove-Item -Force dist\_redirects -ErrorAction SilentlyContinue   # Workers SPA uses wrangler.toml not_found_handling
npx wrangler deploy
```

`dashboard/wrangler.toml` sets `not_found_handling = "single-page-application"`. Do **not** upload Pages-style `/* → /index.html 200` `_redirects` to Workers (infinite-loop rejection).

## Cutover rule

1. Deploy the replacement URL.
2. Run `NEXUS_SHOWCASE_URL=<new> node scripts/verify_phase_9f_public_deploy.mjs`.
3. Only then update README / `docs/phase-9f-public-showcase.md` and publish.
4. Leave the previous workers.dev deployment intact until verification passes.

## Verification

```powershell
$env:NEXUS_SHOWCASE_URL="https://nexus-ops-xf9.pages.dev"
node scripts/verify_phase_9f_public_deploy.mjs
```

Confirm: HTTPS, disclosure banner, filters, record detail, mobile viewport, evidence links, no requests to loopback/private APIs.

After public GitHub push: confirm **CI Verify** and **CI Linux IQ** succeed on [Actions](https://github.com/Ibrahem-Ali-99/nexus-ops/actions).

## Future updates

1. Change fixtures/UI in the private working tree; sanitize; package via `scripts/package_phase_9d_release.py` (includes `phase-9f-*`).
2. Forward-commit to public curated `main` (do not force-push private history).
3. Rebuild showcase and redeploy Pages (or Workers fallback) from `dashboard/dist`.
4. Re-run public verification; update docs only if the URL changes.
5. No purchases; no operational compose changes for showcase updates.

## Incident / kill switch

- Cloudflare dashboard → Pages/Workers → delete deployment or unpublish project.
- Rotate any deploy API token immediately if exposed.
- README should not advertise a dead URL; prefer a short “temporarily unavailable” note over a broken link.
