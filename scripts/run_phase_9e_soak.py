#!/usr/bin/env python3
"""Phase 9E sustained reliability (soak) runner against nexus-ops-9b-greenfield.

Reproducible:
  py -3 scripts/run_phase_9e_soak.py --preflight-seconds 180
  py -3 scripts/run_phase_9e_soak.py --hours 4   # only if host free RAM >= 4 GiB

Aborts long soaks when host memory contention risks operational stacks.
Never mutates operational nexus-ops / ATLAS / TITAN. Never restarts Docker Desktop/WSL.
"""
from __future__ import annotations

import argparse
import json
import random
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from phase_9e_common import (  # noqa: E402
    RESULTS,
    SOAK_FOUR_HOUR_MIN_FREE_GIB,
    SOAK_PREFLIGHT_MIN_FREE_GIB,
    dashboard_login,
    dashboard_port,
    docker_stats_snapshot,
    espo_port,
    greenfield_restart_count,
    guard_preflight,
    host_memory_gib,
    http_json,
    latency_summary,
    n8n_port,
    psql,
    utc_now,
    write_html,
    write_json,
    write_junit,
)

OUT_JSON = RESULTS / "phase-9e-soak-results.json"
OUT_JUNIT = RESULTS / "phase-9e-soak-junit.xml"
OUT_HTML = RESULTS / "phase-9e-soak-report.html"
BASELINE_BEFORE = RESULTS / "phase-9e-ops-baseline-soak-before.json"
BASELINE_AFTER = RESULTS / "phase-9e-ops-baseline-soak-after.json"


def probe_health() -> tuple[str, float, str]:
    started = time.perf_counter()
    url = f"http://127.0.0.1:{n8n_port()}/healthz"
    try:
        with urllib.request.urlopen(url, timeout=8) as resp:
            return "success", (time.perf_counter() - started) * 1000, f"n8n:{resp.status}"
    except Exception as exc:  # noqa: BLE001
        return "infra_failure", (time.perf_counter() - started) * 1000, f"n8n:{exc}"


def probe_dashboard(opener) -> tuple[str, float, str]:
    started = time.perf_counter()
    base = f"http://127.0.0.1:{dashboard_port()}"
    status, _, _ = http_json("GET", f"{base}/api/overview?days=0", headers={"Origin": base}, opener=opener, timeout=12)
    ms = (time.perf_counter() - started) * 1000
    if status == 200:
        return "success", ms, f"dashboard:{status}"
    if status in {401, 403}:
        return "business_rejection", ms, f"dashboard:{status}"
    return "infra_failure", ms, f"dashboard:{status}"


def probe_espo() -> tuple[str, float, str]:
    started = time.perf_counter()
    url = f"http://127.0.0.1:{espo_port()}/api/v1/App/user"
    try:
        urllib.request.urlopen(url, timeout=8)
        return "business_rejection", (time.perf_counter() - started) * 1000, "espo:200_unexpected"
    except urllib.error.HTTPError as exc:
        ms = (time.perf_counter() - started) * 1000
        if exc.code in {401, 403}:
            return "success", ms, f"espo_auth_boundary:{exc.code}"
        return "infra_failure", ms, f"espo:{exc.code}"
    except Exception as exc:  # noqa: BLE001
        return "infra_failure", (time.perf_counter() - started) * 1000, f"espo:{exc}"


def probe_db() -> tuple[str, float, str]:
    started = time.perf_counter()
    try:
        value = psql("SELECT 1;")
        ms = (time.perf_counter() - started) * 1000
        if value == "1":
            return "success", ms, "db:1"
        return "infra_failure", ms, f"db:{value!r}"
    except Exception as exc:  # noqa: BLE001
        return "infra_failure", (time.perf_counter() - started) * 1000, f"db:{exc}"


def queue_depth() -> dict[str, Any]:
    try:
        raw = psql(
            """
            SELECT coalesce(json_agg(row_to_json(q)), '[]'::json)::text FROM (
              SELECT processing_status AS status, count(*) AS count
              FROM nexus_ops.incoming_emails
              GROUP BY 1 ORDER BY 1
            ) q;
            """
        )
        return json.loads(raw or "[]")
    except Exception as exc:  # noqa: BLE001
        return {"error": str(exc)}


def db_size_bytes() -> int | None:
    try:
        raw = psql("SELECT pg_database_size(current_database());")
        return int(raw)
    except Exception:  # noqa: BLE001
        return None


def run_soak(duration_s: float, rate_per_min: float) -> dict[str, Any]:
    interval = 60.0 / max(rate_per_min, 0.1)
    opener = dashboard_login()
    started = time.perf_counter()
    ends = started + duration_s
    samples: list[dict[str, Any]] = []
    latencies = {"health": [], "dashboard": [], "espo": [], "db": []}
    counts = {"success": 0, "business_rejection": 0, "infra_failure": 0, "human_review_expected": 0}
    resource_series = []
    restarts_before = greenfield_restart_count()
    db_before = db_size_bytes()
    queue_before = queue_depth()
    duplicate_checks = 0
    duplicate_failures = 0

    next_resource = started
    while time.perf_counter() < ends:
        loop_start = time.perf_counter()
        probes = [
            ("health", probe_health),
            ("espo", probe_espo),
            ("db", probe_db),
            ("dashboard", lambda: probe_dashboard(opener)),
        ]
        # Mixed arrival: shuffle lightly
        random.shuffle(probes)
        with ThreadPoolExecutor(max_workers=4) as pool:
            futs = {pool.submit(fn): name for name, fn in probes}
            for fut in as_completed(futs):
                name = futs[fut]
                kind, ms, detail = fut.result()
                counts[kind] = counts.get(kind, 0) + 1
                latencies[name].append(ms)
                samples.append({"t": utc_now(), "probe": name, "kind": kind, "ms": round(ms, 2), "detail": detail})

        # Lightweight duplicate side-effect check: repeated read-only overview must not create approvals.
        before = psql("SELECT count(*) FROM nexus_ops.approval_requests;")
        probe_dashboard(opener)
        after = psql("SELECT count(*) FROM nexus_ops.approval_requests;")
        duplicate_checks += 1
        if before != after:
            duplicate_failures += 1

        now = time.perf_counter()
        if now >= next_resource:
            resource_series.append(
                {
                    "t": utc_now(),
                    "host_memory": host_memory_gib(),
                    "stats": docker_stats_snapshot(),
                    "queue": queue_depth(),
                    "db_bytes": db_size_bytes(),
                }
            )
            next_resource = now + max(30.0, duration_s / 6)

        # Controlled arrival
        elapsed = time.perf_counter() - loop_start
        sleep_for = max(0.0, interval - elapsed)
        # Abort if free RAM collapses
        mem = host_memory_gib()
        if mem["free_gib"] < SOAK_PREFLIGHT_MIN_FREE_GIB:
            return {
                "aborted": True,
                "abort_reason": f"host free RAM {mem['free_gib']:.2f} GiB below {SOAK_PREFLIGHT_MIN_FREE_GIB}",
                "elapsed_s": round(time.perf_counter() - started, 2),
                "counts": counts,
                "latencies": {k: latency_summary(v) for k, v in latencies.items()},
                "samples_tail": samples[-50:],
                "resource_series": resource_series,
                "queue_before": queue_before,
                "queue_after": queue_depth(),
                "db_bytes_before": db_before,
                "db_bytes_after": db_size_bytes(),
                "restarts_before": restarts_before,
                "restarts_after": greenfield_restart_count(),
                "duplicate_checks": duplicate_checks,
                "duplicate_failures": duplicate_failures,
            }
        time.sleep(sleep_for)

    elapsed = time.perf_counter() - started
    restarts_after = greenfield_restart_count()
    return {
        "aborted": False,
        "elapsed_s": round(elapsed, 2),
        "target_duration_s": duration_s,
        "arrival_rate_per_min": rate_per_min,
        "counts": counts,
        "throughput_ops_per_min": round(sum(counts.values()) / max(elapsed / 60.0, 1e-6), 2),
        "latencies": {k: latency_summary(v) for k, v in latencies.items()},
        "samples_count": len(samples),
        "samples_tail": samples[-80:],
        "resource_series": resource_series,
        "queue_before": queue_before,
        "queue_after": queue_depth(),
        "db_bytes_before": db_before,
        "db_bytes_after": db_size_bytes(),
        "db_growth_bytes": None if db_before is None else (db_size_bytes() or 0) - db_before,
        "restarts_before": restarts_before,
        "restarts_after": restarts_after,
        "restart_deltas": {
            name: restarts_after.get(name, 0) - restarts_before.get(name, 0) for name in sorted(set(restarts_before) | set(restarts_after))
        },
        "duplicate_checks": duplicate_checks,
        "duplicate_failures": duplicate_failures,
        "classification_note": (
            "success includes healthy boundaries (e.g. EspoCRM 401). "
            "business_rejection is expected auth/policy denial. "
            "infra_failure is unexpected availability/error."
        ),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preflight-seconds", type=int, default=180, help="Short soak duration used when 4h is unsafe")
    parser.add_argument("--hours", type=float, default=0.0, help="Request sustained soak hours (requires free RAM)")
    parser.add_argument("--rate-per-min", type=float, default=8.0, help="Mixed probe batches per minute")
    parser.add_argument("--force-long", action="store_true", help="Attempt long soak even below RAM floor (not recommended)")
    args = parser.parse_args()

    pre = guard_preflight()
    write_json(BASELINE_BEFORE, pre["operational_baseline"])
    mem = pre["host_memory"]
    cases = []

    long_requested = args.hours >= 4.0
    allow_long = args.force_long or mem["free_gib"] >= SOAK_FOUR_HOUR_MIN_FREE_GIB
    if long_requested and not allow_long:
        duration_s = float(args.preflight_seconds)
        blocker = {
            "four_hour_soak": "blocked",
            "reason": (
                f"Host free RAM {mem['free_gib']:.2f} GiB < {SOAK_FOUR_HOUR_MIN_FREE_GIB} GiB floor; "
                "operational + greenfield stacks already resident. Executed short preflight soak only."
            ),
            "host_memory": mem,
        }
        cases.append(
            {
                "id": "9E-SOAK-4H",
                "status": "skip",
                "detail": blocker["reason"],
                "duration_s": 0.0,
            }
        )
    elif long_requested:
        duration_s = args.hours * 3600.0
        blocker = None
    else:
        duration_s = float(args.preflight_seconds)
        blocker = {
            "four_hour_soak": "not_requested",
            "note": "Pass --hours 4 when free RAM permits.",
            "host_memory": mem,
        }

    if mem["free_gib"] < SOAK_PREFLIGHT_MIN_FREE_GIB and not args.force_long:
        summary = {
            "ok": False,
            "aborted_before_start": True,
            "reason": f"free RAM {mem['free_gib']:.2f} GiB below preflight floor",
            "blocker": blocker,
        }
        write_json(OUT_JSON, {"summary": summary, "cases": cases})
        print(json.dumps(summary, indent=2))
        return 2

    result = run_soak(duration_s, args.rate_per_min)
    post = guard_preflight()
    write_json(BASELINE_AFTER, post["operational_baseline"])

    infra_fail = int(result.get("counts", {}).get("infra_failure", 0))
    dup_fail = int(result.get("duplicate_failures", 0))
    restart_growth = sum(v for v in (result.get("restart_deltas") or {}).values() if v > 0)
    soak_ok = (not result.get("aborted")) and infra_fail == 0 and dup_fail == 0 and restart_growth == 0

    cases.append(
        {
            "id": "9E-SOAK-RUN",
            "status": "pass" if soak_ok else "fail",
            "detail": (
                f"elapsed={result.get('elapsed_s')}s infra_failures={infra_fail} "
                f"dup_fail={dup_fail} restart_growth={restart_growth} aborted={result.get('aborted')}"
            ),
            "duration_s": float(result.get("elapsed_s") or 0),
        }
    )
    cases.append(
        {
            "id": "9E-SOAK-OPS-PRESERVED",
            "status": "pass"
            if pre["operational_baseline"].get("volumes") == post["operational_baseline"].get("volumes")
            else "fail",
            "detail": "operational volumes compared before/after",
            "duration_s": 0.0,
        }
    )

    summary = {
        "phase": "9E",
        "kind": "soak_reliability",
        "ok": soak_ok and all(c["status"] != "fail" for c in cases),
        "duration_s": result.get("elapsed_s"),
        "requested_hours": args.hours,
        "blocker": blocker,
        "host_memory_before": mem,
        "host_memory_after": post["host_memory"],
        "finished_at": utc_now(),
    }
    payload = {"summary": summary, "cases": cases, "soak": result, "preflight": pre}
    write_json(OUT_JSON, payload)
    write_junit(OUT_JUNIT, "phase-9e-soak", cases)
    write_html(OUT_HTML, "Phase 9E Soak Reliability", summary, cases)
    print(json.dumps(summary, indent=2))
    return 0 if summary["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
