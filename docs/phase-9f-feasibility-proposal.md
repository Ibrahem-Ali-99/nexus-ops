# Phase 9F — Feasibility Proposal (Design Approval Checkpoint)

**Status:** **Approved** — Option **1 + 2** (2026-12-04). Implementation landed locally as a static showcase + supervised walkthrough runbook. **Public deployment and external account changes remain blocked** pending explicit authorization.  
**Date:** 2026-12-04  
**Baseline:** Phase 9E/9E.1 published; OpenSSL dashboard CVEs cleared; four-hour soak and full-stack DR remain incomplete; production readiness **not** claimed.

## Objective

Choose the lowest-cost path that lets a customer experience **genuine product functionality** (not a slide deck), under explicit security limits.

Priority order from the owner brief: **zero-cost first**, then on-demand isolation, then dedicated GPU only if required.

---

## Option 1 — Free hosted interactive dashboard + precomputed business records

### Concept
Host only the **operations dashboard** (and a read-oriented Postgres projection) on a free-tier host (e.g. static front-end + free Postgres/SQLite snapshot, or ephemeral free PaaS). Seed **precomputed** Phase 9C-style synthetic business rows (inbox, finance, sales, support, approvals). No live Ollama / n8n worker loop.

### Customer interaction
| Can do | Cannot do |
| --- | --- |
| Browse overview / queues / audit-style views | Live AI re-inference on new emails |
| Approve/reject against pre-seeded rows (if write path enabled carefully) | Full workflow orchestration changes |
| See real UI and trust-boundary messaging | EspoCRM live sync / Gmail / Telegram |

### Security requirements
- Synthetic data only; no personal mailboxes
- Strong auth + HTTPS; rate limits (still an open 9E.1 gap for production showcase)
- No outbound publishers; no secrets for live channels
- Separate DB from operational `nexus-ops`
- Session `Secure` cookies; loopback-origin lessons adapted to hosted origin allowlist

### Cost
| Item | Estimate |
| --- | --- |
| Hosting (free tier) | **$0** if within free quotas |
| Domain/TLS | $0 with platform TLS or existing free DNS |
| GPU | **$0** (no inference) |
| Operator time | Moderate (seed scripts + auth/rate-limit hardening) |

### Limitations
- Not a full-stack product demo of AI latency/quality
- Write actions must be carefully scoped or read-only to avoid abuse on free hosts
- Free-tier cold starts / sleep policies may hurt UX
- Does **not** close soak/DR incompleteness

### Fit score for “genuine functionality at $0”
**High for UI + business-record experience**, low for live AI/workflows.

---

## Option 2 — On-demand isolated full-stack access

### Concept
Spin a **time-boxed** disposable stack (greenfield-like) when a supervised session starts: n8n + Postgres + dashboard (+ optional EspoCRM). Customer or prospect uses loopback tunnel / VPN / temporary SSH reverse proxy under operator supervision. Tear down after session.

### Customer interaction
| Can do | Cannot do (unless provisioned) |
| --- | --- |
| Drive workflows on synthetic fixtures | Unsupervised public internet access |
| Trigger classification / extraction if model present | Always-on availability |
| Exercise dashboard approvals end-to-end | Multi-tenant concurrent demos without more hosts |

### Security requirements
- Disposable volumes only (`nexus-ops-9b-greenfield` / future `nexus-ops-9f-demo-*` allowlists)
- Never attach operational volumes
- Inactive Gmail/Telegram; synthetic corpus only
- Session time limits; kill switch; no public `0.0.0.0` binds without auth edge
- Prefer operator-mediated access (screen share / supervised tunnel) at $0

### Cost
| Item | Estimate |
| --- | --- |
| Local supervised demo on existing workstation | **$0** (uses current hardware; contend with ops/atlas/titan/forge RAM) |
| Free tunnel (e.g. ephemeral) | $0 but **security risk** — not recommended without auth edge |
| Cloud VM spot/on-demand (if authorized later) | typically **\$5–40/demo-day** depending on region/size — **purchase requires separate approval** |

### Limitations
- Current host often &lt;4 GiB free RAM → cannot safely run long soaks or heavy concurrent stacks (evidenced in 9E)
- Without GPU, interactive `qwen3:8b` is poor (prior ~151s warm CPU)
- Operator must be present; not self-serve 24/7

### Fit score for “genuine functionality at $0”
**Highest fidelity at $0** when supervised on the existing machine with synthetic data; constrained by RAM/GPU contention.

---

## Option 3 — Dedicated GPU-backed deployment

### Concept
Always-on or scheduled GPU instance with full stack + `qwen3:8b` for interactive AI proposals and customer-driven scenarios.

### Customer interaction
Near-complete product path: intake → inference → gates → dashboard review, with acceptable latency.

### Security requirements
All of Option 2 plus:
- Hardened public or allowlisted edge (TLS, WAF/rate limits)
- Image advisory posture maintained (OpenSSL remediation baseline from 9E.1)
- Off-host backups / DR targets if multi-session
- Cost controls / auto-shutdown

### Cost
| Item | Estimate |
| --- | --- |
| Cloud GPU (T4/L4 class, illustrative) | often **\$0.40–1.50+/hr** → **\$10–50+/demo-day** or **hundreds \$/mo** always-on |
| Idle without shutdown | High waste |
| Purchases | **Forbidden in this checkpoint** — requires explicit budget approval |

### Limitations
- Not zero-cost
- Still not “production ready” without governance, monitoring, soak evidence

### Fit score for “genuine functionality at $0”
**Fails zero-cost priority** unless deferred until budget authorization.

---

## Comparison matrix

| Criterion | Opt 1 Free dashboard + precomputed | Opt 2 On-demand full-stack | Opt 3 Dedicated GPU |
| --- | --- | --- | --- |
| Cash cost (default) | **$0** | **$0** supervised local | **Paid** |
| Genuine UI + business records | Strong | Strong | Strong |
| Genuine live AI workflows | Weak | Medium (CPU) / Strong (if GPU later) | Strong |
| Security blast radius | Smallest | Medium (session-scoped) | Largest |
| Depends on incomplete soak/DR | No | Partially (session reliability) | Yes for sustained claims |
| Aligns with “zero-cost first” | **Best** | **Best for fidelity at $0** | Deferred |

---

## Recommendation (for approval)

1. **Near-term (zero-cost):** Implement Option **1** as a **read-first** restricted showcase of the real dashboard against precomputed synthetic records, plus optional supervised Option **2** sessions on the existing workstation for prospects who need workflow depth — without public port exposure.
2. **Do not** start Option **3** until a separate purchase authorization and soak/DR completion plan exist.
3. Before any outsider-reachable Option 1/2 edge: close **rate-limit** gap and document synthetic-only scope (see `docs/phase-9e-customer-exposure-readiness.md`).

## Explicit non-goals (still in force)

- No purchases
- No operational infrastructure changes for the public surface
- No public service exposure until authorized
- No Docker Desktop/WSL restarts
- No dedicated GPU hosting (Option 3 deferred)

## Approval outcome

**Selected: C / Option 1 + Option 2** — free public interactive dashboard prioritized; supervised full-stack optional; GPU deferred.

### Authorization still required before

1. Creating/using a Cloudflare (or GitHub Pages) project for public hosting  
2. DNS / custom domain changes  
3. Any outsider-reachable Option 2 edge beyond screen-share / loopback
