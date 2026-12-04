# Phase 9E — Reliability qualification

Isolated greenfield soak evidence with abort gates that protect operational NEXUS OPS, ATLAS, TITAN, and Forge.

## Reproducible runners

```powershell
py -3 scripts/run_phase_9e_reliability.py --hours 4
py -3 scripts/run_phase_9e_failure_recovery.py
```

Artifacts: `eval/results/phase-9e-reliability-results.json`, `-junit.xml`, `-report.html`, `phase-9e-reliability-preflight.json`, `phase-9e-failure-recovery.json`.

Legacy short soak helper remains at `scripts/run_phase_9e_soak.py`.

## Abort thresholds (defined before run)

| Gate | Threshold | Effect |
| --- | --- | --- |
| Preflight free RAM | ≥ 1.0 GiB | Abort before workload if below |
| Four-hour free RAM | ≥ 4.0 GiB | Do not authorize 4h soak |
| Foreign core degrade | Restarting/unhealthy on running ops/atlas/titan/forge cores | Blocks 4h; aborts authorized soak |
| Foreign CPU / mem | ≥ 90% CPU or ≥ 95% mem on monitored foreign container | Same |
| Metrics sidecars | exporters / grafana / prometheus | Recorded as non-critical; do not alone abort |

## Resource gate (this workstation run)

| Gate | Observed | Effect |
| --- | --- | --- |
| Preflight free RAM | 2.69 GiB → 1.70 GiB | Preflight allowed |
| Four-hour free RAM | 1.70 GiB after preflight | **4h soak not authorized** |
| Foreign | `titan-kafka-exporter-1` restarting (non-critical sidecar) | Recorded; non-aborting for authorization |
| Foreign CPU/mem hot | none | OK |

**Blocker:** sustained four-hour qualification is incomplete due to host free RAM below 4 GiB while operational greenfield + ops + adjacent stacks remain resident. No Docker Desktop/WSL restart performed. No operational mutations.

## Measured preflight (900 s / 15 minutes)

| Metric | Value |
| --- | --- |
| Duration | 900.11 s |
| Mixed throughput | 31.73 ops/min |
| Success / business_rejection / infra_failure | 476 / 0 / 0 |
| Duplicate side-effect failures | 0 |
| DB growth | 0 bytes |
| n8n health p50 / p95 | 2.93 ms / 26.32 ms |
| Dashboard overview p50 / p95 | 151.71 ms / 348.29 ms |
| EspoCRM auth-boundary p50 / p95 | 9.71 ms / 31.79 ms |
| DB probe p50 / p95 | 552.04 ms / 1012.81 ms |

Classification: EspoCRM HTTP 401 counts as success (auth boundary). Unexpected transport/5xx counts as infrastructure failure.

## Controlled failure recovery (greenfield)

| Scenario | Recovery (s) | Result |
| --- | --- | --- |
| Postgres stop/start | 0.09 | pass |
| Ollama stop/start | 0.00 | pass |
| EspoCRM stop/start | 2.07 | pass |
| Dashboard interruption | 2.07 | pass |
| n8n runtime restart | 4.06 | pass |
| Notification delivery failure | n/a (inactive publishers) | controlled substitute |

Operational volumes unchanged. No host crash. No Docker Desktop restart.

## Sustained reliability status

`sustained_reliability_qualification: incomplete` — completed duration **900.11 s**; four-hour soak not authorized.

Operational volumes unchanged across the reliability run.
