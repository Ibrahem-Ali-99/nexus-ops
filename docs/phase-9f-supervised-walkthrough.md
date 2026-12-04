# Phase 9F — Option 2 supervised full-stack walkthrough

**Status:** Runbook only. **Do not** expose the local stack publicly.  
**Availability:** Subject to host RAM/GPU contention and **separate security approval** per session.

## Purpose

Provide a prospect with a time-boxed, operator-mediated experience of genuine NEXUS OPS workflows (intake → inference → gates → dashboard) on disposable/greenfield resources — without purchasing cloud GPU capacity and without opening public ports.

## Preconditions

1. Owner authorizes the session (participants, duration, synthetic-data-only confirmation).
2. Host free RAM is adequate for greenfield + operational coexistence (prior 9E evidence: 4h soak blocked below ~4 GiB free).
3. Use `nexus-ops-9b-greenfield` (or a future disposable `nexus-ops-9f-demo-*` allowlisted project) — **never** attach operational volumes.
4. Gmail / Telegram / payment publishers remain inactive.
5. No Cloudflare tunnel / ngrok / public bind of dashboard, n8n, Postgres, or EspoCRM unless a **separate** security approval explicitly allows an authenticated edge (default: **deny**).

## Preferred access modes (ascending risk)

1. **Screen share** of operator browser on `127.0.0.1` greenfield dashboard (default).
2. **Same-room / VPN to operator workstation** with loopback-only services.
3. Authenticated temporary reverse proxy — **not authorized by this runbook**; requires a dedicated security review.

## Session checklist

1. Capture operational baseline (compose ps / free RAM) before start.
2. Confirm greenfield health (`dashboard` `/healthz`, postgres, n8n).
3. Load synthetic fixtures only; brief the prospect that live customer mailboxes are out of scope.
4. Demonstrate: email classification/routing, invoice review, sales/support records, monitoring traces, approval path.
5. Do not share operator passwords off-channel; if prospect drives the keyboard locally, rotate password after the session.
6. Tear down any session-only credentials; leave greenfield in a known state.
7. Record session notes (duration, scenarios shown, incidents) under `eval/results/` if evidence is required.

## Explicit prohibitions

- Publishing local ports to `0.0.0.0`
- Using free tunnels without auth edge approval
- Pointing prospects at operational `nexus-ops` data
- Claiming soak/DR completion or production readiness during the walkthrough
- Purchasing GPU hosts under this runbook (Option 3 remains deferred)

## After-action

Restore any temporary dashboard password; confirm foreign stacks (ATLAS/TITAN/Forge/ops) healthy; file residual risks in the session note.
