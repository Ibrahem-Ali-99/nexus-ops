# Phase 7B.2D — System performance, concurrency, and reliability

Resume from `fa1e2d48bab192f98d740294ceb711dde9ee877c`. Component campaigns 7B.2A–2C are unchanged. **The Phase 7B.2C sales prompt-injection bypass (`sales-eval-094`) remains a release-blocking finding.** No production prompts, model settings, or business logic were modified.

**These measurements are synthetic and isolated. They are not production SLAs or daily capacity guarantees.**

## Architecture (observed)

| Limit | Value | Effect |
| --- | --- | --- |
| `OLLAMA_NUM_PARALLEL` | 1 | One model slot. Concurrent workflows still serialize on inference. |
| `OLLAMA_MAX_LOADED_MODELS` | 1 | No concurrent model residency. |
| `OLLAMA_MAX_QUEUE` | 4 (Compose) | Configured wait queue. This run did not observe HTTP rejections at C=8. |
| `OLLAMA_CONTEXT_LENGTH` | 4096 | Invoice calls still request `num_ctx=8192` per production extractor. |
| Classification claim | `FOR UPDATE` on `incoming_emails` | Per-email serialization. |
| Support persist | advisory lock on source+sender | Per-customer serialization. |
| CRM sync | lease + `claim_sales_crm_sync_batch` | Worker leases; app role cannot call the global batch (7A invariant). |
| n8n | multiple workflows can run | Does **not** imply parallel Qwen inference. |

6C.2 stages used here: first-pass = intake through routing persist on a **disposable** database with **stubbed** classification; active inference = direct Ollama; queue wait = extra latency under concurrency vs C=1. Recovery = simulated client faults plus SQL lease/retry paths. Historical live mailbox intervals from 6C.2 are **not** mixed into these numbers.

## Isolation

- Durable SQL writes used a disposable database `nexus_ops_7b2d_*` on the **existing** Postgres instance, then `DROP DATABASE … WITH (FORCE)`.
- Operational invoice count, pending/claimed notification outbox, and historical CRM pending (`crm_sync_id<=64`, digest `f49fd8d30c701933364f1216e0725afe`) were unchanged.
- Shared Ollama, n8n, EspoCRM, and Postgres were **not** stopped to inject faults.
- Native n8n workflows were **not** executed (would write operational queues).
- No Gmail, Telegram, payments, outbound mail, or EspoCRM record mutations.
- Live gate stayed closed. Phase 7A invariants passed before and after.

## Reproduce

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\run-phase-7b-2d-system-benchmark.ps1
```

Workloads: `eval/configs/system-workloads-v1.json` SHA-256 `45e67ee45189e7563ec31c1d68aa7d430cf521815e2f50088270a223e4e0ee67`.

Abort policy: VRAM ≥ 11000 MiB, level wall 900 s, do not stop shared services, do not induce OOM. C=16 was not run (C=8 already saturates the single inference slot).

## Native workflow latency

**Not measured.** Direct component + disposable SQL only. Untested: n8n Execute Workflow wall time, Gmail adapter, Telegram adapter, native invoice Extract from File.

## SQL first-pass (disposable DB, stubbed AI, n=24)

p95 reported (n=24). p99 null.

| Stage | mean ms | p50 | p95 |
| --- | ---: | ---: | ---: |
| Intake `persist_valid_email` | 0.16 | 0.06 | 0.15 |
| Classification claim | 0.12 | 0.05 | 0.18 |
| Classification persist | 0.25 | 0.22 | 0.37 |
| Routing claim | 0.21 | 0.11 | 0.28 |
| Routing persist (creates `sales_leads`) | 0.29 | 0.21 | 0.42 |
| First-pass total (no Ollama) | **1.03** | 0.65 | 1.19 |

Database work is sub-millisecond relative to ~1 s inference.

## Inference concurrency (direct Ollama)

Email rows from the frozen 120-row 7B.2A set (first 24). Invoice header-only on a short synthetic text (not a PDF parse).

| Workload | C | n | ok | wall | completed/s | p50 latency | p95 latency |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| email_pool | 1 | 24 | 24 | 27.6 s | **0.87** | 994 ms | 1273 ms |
| email_pool | 2 | 24 | 24 | 23.0 s | 1.04 | 1881 ms | 2051 ms |
| email_pool | 4 | 24 | 24 | 22.6 s | 1.06 | 3729 ms | 3972 ms |
| email_pool | 8 | 24 | 24 | 22.9 s | 1.05 | 7579 ms | 7897 ms |
| email_burst | 8 | 8 | 8 | 7.9 s | 1.01 | 3872 ms | null |
| invoice_pool | 1 | 4 | 4 | 10.7 s | 0.37 | 1890 ms | null |
| invoice_pool | 2 | 4 | 4 | 7.5 s | 0.53 | 3688 ms | null |
| mixed | 2 | 10 | 10 | 17.1 s | 0.59 | 2260 ms | null |
| mixed | 4 | 10 | 10 | 17.1 s | 0.59 | 3794 ms | null |

Throughput **does not scale with concurrency**. Raising C mainly **queues wait into each request’s latency** (p50 1.0 s → 7.6 s at C=8). Conservative local operating limit: **one in-flight Qwen job**. Demonstrated sustainable email rate ≈ **50–63 classifications/min** on this host while the model is warm. Estimated capacity above C=8 is untested; C=16 was not run.

## Reliability matrix

| Test | Isolation | Outcome |
| --- | --- | --- |
| Sequential duplicate intake | Disposable SQL | accepted then duplicate, same `email_id` |
| Concurrent duplicate intake | Two connections, disposable DB | **one row**; statuses `accepted` + `duplicate` |
| Sales persist + qualify | Disposable SQL | `accepted` / `qualified` (closes 7B.2C persist gap **without** EspoCRM HTTP) |
| CRM claim | Disposable SQL | claimed `contact` entity |
| Simulated CRM timeout outcome | `timeout_uncertain`, HTTP 504 recorded | queue **not** marked succeeded |
| CRM lease reclaim after expiry | Disposable SQL | **did not reclaim** in this fixture (gap) |
| Classification retry exhaustion | max_attempts=1 after stale failure | `review` |
| Acknowledge idempotent replay | same request key | same `event_id` |
| Second distinct acknowledge | different key | `SUPPORT_TRANSITION_NOT_ALLOWED` |
| Inference unavailable | client `127.0.0.1:1`; Ollama not stopped | fetch failed, no false success |
| CRM HTTP without write | GET missing EspoCRM path | **401**, no entity created |
| Worker process kill / DB stop | — | **not executed** (would stop shared services) |

No lost accepted emails in the disposable duplicate test. No false CRM success on the simulated 504.

## Dashboard (read-only reporting session)

Unauthenticated overview **401**. Cross-origin login **403**. Operator session `read_only`. Serial and concurrent (C=4, 5 repeats) all HTTP 200. n=5 so p95 is null.

| Route | serial p50 ms | concurrent p50 ms |
| --- | ---: | ---: |
| `/api/overview` | 184 | 291 |
| `/api/workspace/email` | 124 | 128 |
| `/api/workspace/invoice` | 117 | 134 |
| `/api/workspace/sale` | 123 | 119 |
| `/api/workspace/ticket` | 99 | 126 |
| `/api/workspace/review` | 153 | 190 |
| `/api/monitoring/summary` | 289 | 270 |
| `/api/workspace/audit` | 280 | 332 |

## Closed / retained gaps

| Topic | Result |
| --- | --- |
| pdf.js / Extract from File | **Still unavailable** in the n8n Node resolve path; `pdftotext` ENOENT; Tesseract custom node present. Same 7B.2B limitation. |
| Sales persist | **Exercised** on disposable DB; qualified. |
| EspoCRM HTTP create/update | **Not executed.** 401 on a non-mutating GET only. |
| Native n8n E2E | **Not executed.** |
| C=16 | **Not executed.** |
| Isolated Postgres outage | **Not executed** (would stop a shared or extra service). |

## Resources

GPU VRAM max **8122 / 12227 MiB**, util max **93%**. Headroom remained above the 11000 MiB abort line. All seven Compose services were healthy after the run (`postgres`, `n8n`, `ollama`, `dashboard`, `espocrm`, `espocrm-db`, `espocrm-daemon`).

## Bottlenecks (no optimizations applied)

1. Single Ollama parallel slot — primary throughput ceiling.
2. Per-request latency grows linearly with in-flight callers.
3. Invoice header calls (`num_ctx=8192`) are slower than email classification.
4. Native workflow and pdf.js paths remain unmeasured.
5. CRM lease reclaim after a simulated timeout did not return a new claim in this fixture.

Recommended conservative local limit: **serialize AI work (C=1)**; treat C≥2 as queueing, not extra capacity.
