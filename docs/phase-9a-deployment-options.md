# Phase 9A — Customer-Accessible Deployment Options

**Phase:** 9A (read-only; no purchases; no public exposure of personal stack)  
**Companion:** [Gap audit](phase-9a-customer-acceptance-gap-audit.md)

## Purpose

Identify realistic ways to give a prospective customer **isolated** access to a NEXUS OPS instance for acceptance, without exposing the existing personal deployment and without assuming free GPU hosting is sustainable.

---

## 1. Workload profile (from verified product config)

| Component | Notes | Evidence |
| --- | --- | --- |
| PostgreSQL 18.7 | Internal only | `compose.yaml`, release manifest |
| n8n 2.49.8 + OCR image | Loopback `5679` historically | Manifest / Compose |
| Ollama `qwen3:8b` | `gpus: all`; `OLLAMA_NUM_PARALLEL=1`; ~8 GiB GPU historically after load | Compose; `docs/phase-2.3a-local-ai-infrastructure.md` |
| EspoCRM + MariaDB | Optional profile | Compose profiles |
| Dashboard | Optional profile; loopback `5690` | Compose |
| Reference host | Windows + Docker Desktop + NVIDIA ~12 GiB class; ~16+ GiB RAM recommended for full stack | `docs/deployment-guide.md` |

**Implication:** The documented happy path is a **GPU workstation Compose stack**, not a tiny free PaaS app.

---

## 2. Non-negotiable safety constraints

1. Never publish or tunnel the personal `nexus-ops` deployment.
2. Customer instance must use separate cloud account / VM / volumes / secrets.
3. Keep Gmail / Telegram / live CRM mutation / SLA publishers **inactive** unless a later phase explicitly authorizes a supervised channel.
4. Use synthetic or customer-approved sanitized records only.
5. Terminate outbound actions that could email, message, or write production CRM objects.
6. Provide reset + backup restore drill before inviting outsiders.
7. HTTPS + authentication + rate limiting required for any non-loopback access.

---

## 3. Option analysis

### Option A — Local lab demo (operator-supervised)

| Item | Assessment |
| --- | --- |
| Cost | Electricity + existing GPU hardware (unmeasured; `L-COM-02`) |
| Feasibility | Highest fidelity to verified reference host |
| Customer access | Screen-share / on-site only; or temporary SSH to **isolated** clone — not personal volumes |
| Pros | Matches verified GPU path; no cloud GPU bill |
| Cons | Scheduling friction; hard to give independent after-hours access |
| Fit | Engineering validation and guided walkthroughs |

**Verdict:** Best zero-cloud-cost acceptance path. Not “customer self-serve.”

### Option B — Low-cost CPU VPS (orchestration + dashboard only; AI degraded or remote)

| Provider signal | Official / primary source | Takeaway |
| --- | --- | --- |
| Hetzner Cloud Cost-Optimized | https://www.hetzner.com/cloud/cost-optimized/ | Entry CX23-class listed from about **€5.99/mo excl. VAT** (2 vCPU / 4 GB) — **too small** for full stack |
| Hetzner larger shared plans | Same product family / third-party price mirrors of Hetzner lists | ~**€16–€30/mo** class appears for 16–32 GB RAM shared plans (verify live checkout; stock limited) |
| Oracle Always Free Ampere A1 | https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm | **2 OCPU + 12 GB** total Always Free (1,500 OCPU-hours / 9,000 GB-hours monthly). Idle reclaim risk. Capacity errors common. |
| Fly.io Free plan | https://docs.fly.io/about/free-plan · https://docs.fly.io/about/pricing | Personal org **$5/mo** usage after card; hard limits (e.g. ≤3 machines, volume caps). Not a Docker Compose + GPU substitute. |

| Item | Assessment |
| --- | --- |
| Cost | Free (OCI) to ~€20–€40/mo typical for usable RAM + storage/snapshots |
| AI | CPU Ollama for `qwen3:8b` is **unverified** here and expected to be slow/unstable for interactive demos; Compose currently requires GPU |
| Pros | Cheap isolation, public HTTPS possible with reverse proxy |
| Cons | Breaks documented GPU requirement; ARM (OCI/Hetzner CAX) may need image rebuild validation; still need auth hardening |
| Fit | UI/workflow tour **without** credible local inference — only if product narrative accepts “AI unavailable / stubbed / remote” |

**Verdict:** Feasible for **non-AI surface** demos only unless a later phase measures CPU inference and changes support matrix.

### Option C — CPU VPS + on-demand cloud GPU for inference bursts

| Provider signal | Source | Takeaway |
| --- | --- | --- |
| Runpod Pods | https://www.runpod.io/pricing · https://docs.runpod.io/pods/pricing | Billed per second; storage extra (e.g. volume disk **$0.10/GB/mo** running). RTX 4090 listed about **$0.34/hr** Community / **$0.89/hr** Secure (catalog pages; confirm at deploy time). |
| Always-on math | 730 h × $0.89 | ≈ **$650/mo** for one Secure 4090 left running |
| Burst math | 20 demo hours × $0.89 | ≈ **$18** compute + storage |

| Item | Assessment |
| --- | --- |
| Cost | VPS €16–€40/mo + burst GPU tens of USD per demo day, or hundreds if always-on |
| Pros | Keeps business data on controlled VPS; GPU only when needed |
| Cons | Network trust boundary; latency; engineering to split Ollama; privacy review for prompts/docs leaving VPS |
| Fit | Scheduled customer demos without buying hardware |

**Verdict:** Most realistic **paid** path for interactive AI demos without exposing personal PC. Free GPU is not assumed.

### Option D — Always-on GPU cloud VM hosting full Compose

| Item | Assessment |
| --- | --- |
| Cost | Typically **$200–$700+/mo** depending on GPU/RAM (Runpod Secure 4090 alone can dominate) |
| Pros | Closest to reference architecture in the cloud |
| Cons | Unavoidable sustained cost; still need HTTPS/auth/backup; not “free tier” |
| Fit | Persistent customer pilot if budget approved |

**Verdict:** Technically coherent; commercially not free.

### Option E — Free PaaS / toy tiers (Fly free, OCI micros only, etc.)

| Item | Assessment |
| --- | --- |
| Cost | $0–$5 |
| Feasibility for full NEXUS OPS | **No** — RAM, volume, GPU, and multi-container Compose requirements exceed free PaaS envelopes |
| Risk | Idle reclaim (OCI), surprise billing if limits exceeded (Fly auto move to pay-as-you-go when $5 exhausted) |

**Verdict:** Reject as primary customer-acceptance host for the full product.

---

## 4. Recommended postures by goal

| Goal | Recommended option | Est. monthly cash cost | Notes |
| --- | --- | --- | --- |
| Guided acceptance walkthrough | **A** local supervised | ~$0 cloud | Record session as evidence |
| Independent engineer install proof | Ephemeral blank VM (B without public AI) or local blank disk | €0–€30 | Phase 9B target |
| Customer self-serve demo with AI | **C** burst GPU + hardened VPS | €20–€40 + usage | Requires build work in later phase |
| Persistent pilot | **D** or dedicated GPU workstation | $200+ | Requires production-checklist closure |

---

## 5. Minimum architecture for a customer-accessible instance

```text
Internet
  → TLS reverse proxy (authn: SSO or strong basic/OIDC)
    → dashboard (read/ops limited role)
    → optional n8n UI (viewer or disabled)
  ✗ no direct Postgres/Ollama/MariaDB ports
  ✗ no Gmail/Telegram credential with send scope
Ollama: local GPU or burst remote with allowlisted network
Data: synthetic seed + nightly reset job
Backup: encrypted off-host copy + restore drill evidence
```

Operational controls:

- Rate limit dashboard and inference endpoints
- Resource caps (`OLLAMA_NUM_PARALLEL=1` remains default)
- Kill switch: stop proxy / disable compose profiles
- Audit log retention for demo actions
- Written data deletion / reset SLA for customer content

---

## 6. CPU inference feasibility (current evidence)

| Question | Finding |
| --- | --- |
| Is CPU officially supported? | **No** — Compose pins `gpus: all` |
| Has CPU latency been measured for `qwen3:8b` in this repo? | **No committed measurement found in this audit** |
| Can free 12 GB hosts run full stack + model? | Unlikely / unsupported; model + n8n + Postgres + EspoCRM contend for RAM |

Until a later phase produces measurements, treat CPU-only full-product demos as **speculative**.

---

## 7. Unavoidable costs and limitations (summary)

1. **GPU time** is the dominant cost if interactive local-model UX is required.
2. **Free cloud compute** can host documentation sites or tiny apps — not the verified NEXUS OPS GPU stack.
3. **HTTPS certificates, snapshots, and egress** add small but real costs on VPS providers.
4. **Engineering time** to harden a public demo exceeds the VPS invoice for early phases.
5. **Privacy:** remote GPU providers see prompts/attachments unless inference stays on owned hardware.
6. **ARM vs amd64:** OCI A1 / Hetzner CAX need explicit image compatibility verification.

---

## 8. Decision checklist before any customer access

- [ ] Isolated host provisioned (not personal volumes)
- [ ] Published or tagged commit identified
- [ ] Secrets generated fresh; escrow documented
- [ ] External publishers inactive; verified by ID list
- [ ] Synthetic dataset seeded; reset script tested
- [ ] HTTPS + auth + rate limit verified
- [ ] Backup + restore drill evidence attached
- [ ] Written rules for what the customer may click
- [ ] Cost cap / auto-shutdown for GPU resources
- [ ] Explicit owner approval to expose the demo

No item above was executed in Phase 9A.
