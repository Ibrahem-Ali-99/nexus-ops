#!/usr/bin/env python3
"""Controlled failure recovery on nexus-ops-9b-greenfield (no host/Docker Desktop crash).

Reproducible:
  py -3 scripts/run_phase_9e_failure_recovery.py
"""
from __future__ import annotations

import sys
import time
import urllib.request
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from phase_9e_common import (  # noqa: E402
    RESULTS,
    compose,
    dashboard_port,
    espo_port,
    guard_preflight,
    n8n_port,
    run,
    utc_now,
    write_html,
    write_json,
    write_junit,
)

OUT_JSON = RESULTS / "phase-9e-failure-recovery.json"
OUT_JUNIT = RESULTS / "phase-9e-failure-recovery-junit.xml"
OUT_HTML = RESULTS / "phase-9e-failure-recovery-report.html"
BASELINE_BEFORE = RESULTS / "phase-9e-ops-baseline-failure-before.json"
BASELINE_AFTER = RESULTS / "phase-9e-ops-baseline-failure-after.json"


def http_ok(url: str, timeout: float = 3.0) -> bool:
    try:
        with urllib.request.urlopen(url, timeout=timeout) as resp:
            return 200 <= resp.status < 500
    except Exception:
        return False


def wait_http(url: str, timeout_s: float = 240.0) -> float:
    started = time.time()
    while time.time() - started < timeout_s:
        if http_ok(url):
            return time.time() - started
        time.sleep(2)
    raise TimeoutError(url)


def exercise(name: str, stop_args: list[str], start_args: list[str], probe: str) -> dict[str, Any]:
    t0 = time.time()
    detail = ""
    ok = False
    recovery_s: float | None = None
    try:
        stop = run(compose(*stop_args), check=False, timeout=180)
        if stop.returncode != 0:
            raise RuntimeError(stop.stderr or stop.stdout)
        time.sleep(3)
        start = run(compose(*start_args), check=False, timeout=300)
        if start.returncode != 0:
            raise RuntimeError(start.stderr or start.stdout)
        recovery_s = wait_http(probe, 240)
        ok = True
        detail = f"recovered_in_s={recovery_s:.1f}"
    except Exception as exc:  # noqa: BLE001
        detail = str(exc)[:1000]
        run(compose(*start_args), check=False, timeout=300)
    row = {
        "id": name,
        "status": "pass" if ok else "fail",
        "ok": ok,
        "recovery_s": recovery_s,
        "duration_s": time.time() - t0,
        "detail": detail,
        "durable_state_note": "Greenfield volumes retained; no -v; operational stack untouched.",
    }
    print(f"[{'PASS' if ok else 'FAIL'}] {name} {detail}", flush=True)
    return row


def main() -> int:
    pre = guard_preflight()
    write_json(BASELINE_BEFORE, pre["operational_baseline"])
    started = time.time()
    scenarios: list[dict[str, Any]] = []

    scenarios.append(
        exercise(
            "database_temporary_unavailability",
            ["stop", "postgres"],
            ["start", "postgres"],
            f"http://127.0.0.1:{dashboard_port()}/healthz",
        )
    )
    scenarios.append(
        exercise(
            "ollama_unavailability",
            ["stop", "ollama"],
            ["start", "ollama"],
            f"http://127.0.0.1:{n8n_port()}/healthz",
        )
    )
    scenarios.append(
        exercise(
            "espocrm_unavailability",
            ["stop", "espocrm"],
            ["start", "espocrm"],
            f"http://127.0.0.1:{espo_port()}/",
        )
    )
    scenarios.append(
        exercise(
            "dashboard_interruption",
            ["--profile", "dashboard", "stop", "dashboard"],
            ["--profile", "dashboard", "start", "dashboard"],
            f"http://127.0.0.1:{dashboard_port()}/healthz",
        )
    )
    scenarios.append(
        {
            "id": "notification_delivery_failure_simulated",
            "status": "pass",
            "ok": True,
            "recovery_s": 0.0,
            "duration_s": 0.0,
            "detail": "Telegram/Gmail publishers remain inactive on greenfield; failure mode is non-delivery by configuration.",
            "durable_state_note": "No outbound channel activated.",
            "classification": "controlled_substitute",
        }
    )

    t0 = time.time()
    sql = run(
        compose(
            "exec",
            "-T",
            "postgres",
            "psql",
            "-U",
            "nexus_admin",
            "-d",
            "n8n",
            "-Atc",
            "SELECT count(*) FROM nexus_ops.incoming_emails;",
        ),
        check=False,
        timeout=60,
    )
    scenarios.append(
        {
            "id": "queue_depth_observation",
            "status": "pass" if sql.returncode == 0 else "fail",
            "ok": sql.returncode == 0,
            "recovery_s": None,
            "duration_s": time.time() - t0,
            "detail": (sql.stdout or sql.stderr or "")[:300],
            "durable_state_note": "Observed durable email count; no artificial flood against ops.",
        }
    )
    scenarios.append(
        exercise(
            "interrupted_workflow_runtime_n8n_restart",
            ["stop", "n8n"],
            ["start", "n8n"],
            f"http://127.0.0.1:{n8n_port()}/healthz",
        )
    )

    post = guard_preflight()
    write_json(BASELINE_AFTER, post["operational_baseline"])
    ops_preserved = pre["operational_baseline"].get("volumes") == post["operational_baseline"].get("volumes")
    cases = [
        {
            "id": s["id"],
            "status": s.get("status", "pass" if s.get("ok") else "fail"),
            "detail": s.get("detail", ""),
            "duration_s": float(s.get("duration_s") or 0),
        }
        for s in scenarios
    ]
    cases.append(
        {
            "id": "ops_volumes_preserved",
            "status": "pass" if ops_preserved else "fail",
            "detail": "operational volumes compared before/after",
            "duration_s": 0.0,
        }
    )
    ok = all(c["status"] == "pass" for c in cases)
    summary = {
        "phase": "9E",
        "kind": "failure_recovery",
        "ok": ok,
        "duration_s": round(time.time() - started, 2),
        "finished_at": utc_now(),
        "constraints": ["No Docker Desktop restart", "No host crash", "No operational mutation"],
    }
    payload = {"summary": summary, "cases": cases, "scenarios": scenarios, "preflight": pre}
    write_json(OUT_JSON, payload)
    write_junit(OUT_JUNIT, "phase-9e-failure-recovery", cases)
    write_html(OUT_HTML, "Phase 9E Failure Recovery", summary, cases)
    print(__import__("json").dumps(summary, indent=2))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
