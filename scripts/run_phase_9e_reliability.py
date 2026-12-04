#!/usr/bin/env python3
"""Phase 9E reliability: 15-minute preflight with abort gates, then optional 4-hour soak.

Reproducible:
  py -3 scripts/run_phase_9e_reliability.py
  py -3 scripts/run_phase_9e_reliability.py --hours 4

Stops if free RAM floors fail or operational NEXUS OPS / ATLAS / TITAN / Forge degrade.
Never mutates operational stacks. Never restarts Docker Desktop/WSL.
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
    FOREIGN_DEGRADE_SAMPLES,
    RESULTS,
    SOAK_FOUR_HOUR_MIN_FREE_GIB,
    SOAK_PREFLIGHT_MIN_FREE_GIB,
    abort_conditions_snapshot,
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

OUT_JSON = RESULTS / "phase-9e-reliability-results.json"
OUT_JUNIT = RESULTS / "phase-9e-reliability-junit.xml"
OUT_HTML = RESULTS / "phase-9e-reliability-report.html"
OUT_PREFLIGHT = RESULTS / "phase-9e-reliability-preflight.json"
BASELINE_BEFORE = RESULTS / "phase-9e-ops-baseline-reliability-before.json"
BASELINE_AFTER = RESULTS / "phase-9e-ops-baseline-reliability-after.json"

PREFLIGHT_SECONDS = 15 * 60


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
    try:
        status, _, _ = http_json(
            "GET",
            f"{base}/api/overview?days=0",
            headers={"Origin": base},
            opener=opener,
            timeout=12,
        )
    except Exception as exc:  # noqa: BLE001
        return "infra_failure", (time.perf_counter() - started) * 1000, f"dashboard:{exc}"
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
        return int(psql("SELECT pg_database_size(current_database());"))
    except Exception:  # noqa: BLE001
        return None


def run_workload(
    duration_s: float,
    rate_per_min: float,
    *,
    label: str,
    abort_on_foreign: bool,
) -> dict[str, Any]:
    interval = 60.0 / max(rate_per_min, 0.1)
    opener = dashboard_login()
    started = time.perf_counter()
    ends = started + duration_s
    samples: list[dict[str, Any]] = []
    latencies = {"health": [], "dashboard": [], "espo": [], "db": []}
    counts = {"success": 0, "business_rejection": 0, "infra_failure": 0}
    resource_series: list[dict[str, Any]] = []
    abort_series: list[dict[str, Any]] = []
    restarts_before = greenfield_restart_count()
    db_before = db_size_bytes()
    queue_before = queue_depth()
    duplicate_checks = 0
    duplicate_failures = 0
    degrade_streak = 0
    aborted = False
    abort_reason = ""

    next_resource = started
    while time.perf_counter() < ends:
        loop_start = time.perf_counter()
        # Keep dashboard cookie jar single-threaded; parallelize independent probes only.
        parallel = [("health", probe_health), ("espo", probe_espo), ("db", probe_db)]
        random.shuffle(parallel)
        with ThreadPoolExecutor(max_workers=3) as pool:
            futs = {pool.submit(fn): name for name, fn in parallel}
            for fut in as_completed(futs):
                name = futs[fut]
                kind, ms, detail = fut.result()
                counts[kind] = counts.get(kind, 0) + 1
                latencies[name].append(ms)
                samples.append({"t": utc_now(), "probe": name, "kind": kind, "ms": round(ms, 2), "detail": detail})

        try:
            before = psql("SELECT count(*) FROM nexus_ops.approval_requests;")
            kind, ms, detail = probe_dashboard(opener)
            counts[kind] = counts.get(kind, 0) + 1
            latencies["dashboard"].append(ms)
            samples.append(
                {"t": utc_now(), "probe": "dashboard", "kind": kind, "ms": round(ms, 2), "detail": detail}
            )
            after = psql("SELECT count(*) FROM nexus_ops.approval_requests;")
            duplicate_checks += 1
            if before != after:
                duplicate_failures += 1
        except Exception as exc:  # noqa: BLE001
            counts["infra_failure"] = counts.get("infra_failure", 0) + 1
            samples.append(
                {
                    "t": utc_now(),
                    "probe": "db_dup_check",
                    "kind": "infra_failure",
                    "ms": 0.0,
                    "detail": str(exc)[:300],
                }
            )

        now = time.perf_counter()
        if now >= next_resource:
            abort_snap = abort_conditions_snapshot()
            abort_series.append(abort_snap)
            resource_series.append(
                {
                    "t": utc_now(),
                    "host_memory": abort_snap["host_memory"],
                    "stats": docker_stats_snapshot(include_foreign=True),
                    "queue": queue_depth(),
                    "db_bytes": db_size_bytes(),
                    "abort_reasons": abort_snap["reasons"],
                }
            )
            # Always abort on free-RAM collapse. Foreign abort only during authorized long soak
            # (preflight still records foreign state for 4h authorization gate).
            foreign_bad = bool(abort_snap["foreign"]["degraded"] or abort_snap["foreign"]["resource_hot"])
            ram_bad = abort_snap["host_memory"]["free_gib"] < SOAK_PREFLIGHT_MIN_FREE_GIB
            if ram_bad or (abort_on_foreign and foreign_bad):
                degrade_streak += 1
            else:
                degrade_streak = 0
            if ram_bad or (abort_on_foreign and degrade_streak >= FOREIGN_DEGRADE_SAMPLES):
                aborted = True
                abort_reason = ";".join(abort_snap["reasons"]) or "resource_abort"
                break
            next_resource = now + max(30.0, duration_s / 10)

        elapsed = time.perf_counter() - loop_start
        time.sleep(max(0.0, interval - elapsed))

    elapsed = time.perf_counter() - started
    restarts_after = greenfield_restart_count()
    return {
        "label": label,
        "aborted": aborted,
        "abort_reason": abort_reason,
        "elapsed_s": round(elapsed, 2),
        "target_duration_s": duration_s,
        "arrival_rate_per_min": rate_per_min,
        "counts": counts,
        "throughput_ops_per_min": round(sum(counts.values()) / max(elapsed / 60.0, 1e-6), 2),
        "latencies": {k: latency_summary(v) for k, v in latencies.items()},
        "samples_count": len(samples),
        "samples_tail": samples[-80:],
        "resource_series": resource_series,
        "abort_series_tail": abort_series[-12:],
        "queue_before": queue_before,
        "queue_after": queue_depth(),
        "db_bytes_before": db_before,
        "db_bytes_after": db_size_bytes(),
        "db_growth_bytes": None if db_before is None else (db_size_bytes() or 0) - db_before,
        "restarts_before": restarts_before,
        "restarts_after": restarts_after,
        "restart_deltas": {
            name: restarts_after.get(name, 0) - restarts_before.get(name, 0)
            for name in sorted(set(restarts_before) | set(restarts_after))
        },
        "duplicate_checks": duplicate_checks,
        "duplicate_failures": duplicate_failures,
    }


def evaluate_run(result: dict[str, Any]) -> tuple[bool, str]:
    infra_fail = int(result.get("counts", {}).get("infra_failure", 0))
    dup_fail = int(result.get("duplicate_failures", 0))
    restart_growth = sum(v for v in (result.get("restart_deltas") or {}).values() if v > 0)
    if result.get("aborted"):
        return False, f"aborted:{result.get('abort_reason')}"
    if infra_fail:
        return False, f"infra_failures={infra_fail}"
    if dup_fail:
        return False, f"duplicate_side_effects={dup_fail}"
    if restart_growth:
        return False, f"restart_growth={restart_growth}"
    return True, "clean"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preflight-seconds", type=int, default=PREFLIGHT_SECONDS)
    parser.add_argument("--hours", type=float, default=4.0, help="Authorized soak hours after preflight (default 4)")
    parser.add_argument("--rate-per-min", type=float, default=8.0)
    parser.add_argument("--skip-long", action="store_true", help="Run preflight only; never attempt 4h")
    args = parser.parse_args()

    pre = guard_preflight()
    write_json(BASELINE_BEFORE, pre["operational_baseline"])
    gates = abort_conditions_snapshot()
    cases: list[dict[str, Any]] = []

    write_json(
        OUT_PREFLIGHT,
        {
            "thresholds": gates["foreign"]["thresholds"],
            "preflight_seconds": args.preflight_seconds,
            "gates_before_preflight": gates,
            "policy": {
                "four_hour_requires_clean_preflight": True,
                "abort_on_foreign_degradation": True,
                "monitored": ["nexus-ops (operational)", "atlas-*", "titan-*", "forge-*"],
            },
        },
    )

    # Hard stop before any workload if RAM below preflight floor
    if gates["host_memory"]["free_gib"] < SOAK_PREFLIGHT_MIN_FREE_GIB:
        summary = {
            "phase": "9E",
            "kind": "reliability",
            "ok": False,
            "sustained_reliability_qualification": "incomplete",
            "reason": f"free RAM {gates['host_memory']['free_gib']:.2f} GiB below preflight floor",
            "completed_duration_s": 0,
            "gates": gates,
            "finished_at": utc_now(),
        }
        write_json(OUT_JSON, {"summary": summary, "cases": cases, "preflight_guard": pre})
        print(json.dumps(summary, indent=2))
        return 2

    print(f"Starting {args.preflight_seconds}s preflight...", flush=True)
    # Wait briefly if dashboard is still starting after prior recovery exercises.
    for _ in range(30):
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{dashboard_port()}/healthz", timeout=3) as resp:
                if resp.status == 200:
                    break
        except Exception:
            time.sleep(2)
    preflight = run_workload(
        float(args.preflight_seconds),
        args.rate_per_min,
        label="preflight_15m",
        abort_on_foreign=False,
    )
    preflight_ok, preflight_detail = evaluate_run(preflight)
    # Also fail preflight authorization if foreign stacks were degraded at start or mid-run
    gates_after_preflight = abort_conditions_snapshot()
    foreign_block = bool(gates_after_preflight["foreign"]["degraded"] or gates["foreign"]["degraded"])
    ram_block_long = gates_after_preflight["host_memory"]["free_gib"] < SOAK_FOUR_HOUR_MIN_FREE_GIB
    cases.append(
        {
            "id": "9E-REL-PREFLIGHT-15M",
            "status": "pass" if preflight_ok else "fail",
            "detail": (
                f"elapsed={preflight['elapsed_s']}s {preflight_detail} "
                f"throughput={preflight.get('throughput_ops_per_min')}/min"
            ),
            "duration_s": float(preflight.get("elapsed_s") or 0),
        }
    )

    authorize_long = (
        preflight_ok
        and not foreign_block
        and not ram_block_long
        and not args.skip_long
        and args.hours >= 4.0
    )
    soak: dict[str, Any] | None = None
    completed_s = float(preflight.get("elapsed_s") or 0)
    sustained = "incomplete"

    if authorize_long:
        cases.append(
            {
                "id": "9E-REL-4H-AUTHORIZED",
                "status": "pass",
                "detail": (
                    f"preflight clean; free_gib={gates_after_preflight['host_memory']['free_gib']:.2f}; "
                    "foreign stacks not degraded"
                ),
                "duration_s": 0.0,
            }
        )
        print(f"Preflight authorized {args.hours}h soak...", flush=True)
        soak = run_workload(
            args.hours * 3600.0,
            args.rate_per_min,
            label="soak_4h",
            abort_on_foreign=True,
        )
        soak_ok, soak_detail = evaluate_run(soak)
        completed_s += float(soak.get("elapsed_s") or 0)
        cases.append(
            {
                "id": "9E-REL-4H-SOAK",
                "status": "pass" if soak_ok and float(soak.get("elapsed_s") or 0) >= args.hours * 3600.0 * 0.98 else "fail",
                "detail": f"elapsed={soak.get('elapsed_s')}s {soak_detail}",
                "duration_s": float(soak.get("elapsed_s") or 0),
            }
        )
        if soak_ok and float(soak.get("elapsed_s") or 0) >= args.hours * 3600.0 * 0.98:
            sustained = "complete"
        else:
            sustained = "incomplete"
            if cases[-1]["status"] == "pass":
                cases[-1]["status"] = "fail"
    else:
        reasons = []
        if not preflight_ok:
            reasons.append(f"preflight_failed:{preflight_detail}")
        if foreign_block:
            deg = gates.get("foreign", {}).get("degraded") or gates_after_preflight.get("foreign", {}).get("degraded")
            reasons.append(f"foreign_degraded:{[d.get('name') for d in (deg or [])][:6]}")
        if ram_block_long:
            reasons.append(
                f"free_ram={gates_after_preflight['host_memory']['free_gib']:.2f}<{SOAK_FOUR_HOUR_MIN_FREE_GIB}"
            )
        if args.skip_long:
            reasons.append("skip_long_flag")
        cases.append(
            {
                "id": "9E-REL-4H-AUTHORIZED",
                "status": "skip",
                "detail": "; ".join(reasons) or "not_authorized",
                "duration_s": 0.0,
            }
        )
        cases.append(
            {
                "id": "9E-REL-4H-SOAK",
                "status": "skip",
                "detail": "Four-hour soak not authorized; sustained reliability incomplete.",
                "duration_s": 0.0,
            }
        )
        sustained = "incomplete"

    post = guard_preflight()
    write_json(BASELINE_AFTER, post["operational_baseline"])
    cases.append(
        {
            "id": "9E-REL-OPS-PRESERVED",
            "status": "pass"
            if pre["operational_baseline"].get("volumes") == post["operational_baseline"].get("volumes")
            else "fail",
            "detail": "operational volumes compared before/after",
            "duration_s": 0.0,
        }
    )

    ok = all(c["status"] != "fail" for c in cases) and preflight_ok
    summary = {
        "phase": "9E",
        "kind": "reliability",
        "ok": ok,
        "sustained_reliability_qualification": sustained,
        "completed_duration_s": round(completed_s, 2),
        "preflight_seconds_requested": args.preflight_seconds,
        "four_hour_authorized": authorize_long,
        "gates_before": gates,
        "gates_after_preflight": gates_after_preflight,
        "host_memory_after": post["host_memory"],
        "finished_at": utc_now(),
    }
    payload = {
        "summary": summary,
        "cases": cases,
        "preflight_run": preflight,
        "soak_run": soak,
        "guard_preflight": pre,
    }
    write_json(OUT_JSON, payload)
    write_junit(OUT_JUNIT, "phase-9e-reliability", cases)
    write_html(OUT_HTML, "Phase 9E Reliability", summary, cases)
    print(json.dumps(summary, indent=2))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
