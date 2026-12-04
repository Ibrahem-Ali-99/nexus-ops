#!/usr/bin/env python3
"""Phase 9E orchestrator: security → soak → failure recovery → disaster recovery.

  py -3 scripts/run_phase_9e.py
  py -3 scripts/run_phase_9e.py --hours 4

Stops before Phase 9F. Never publishes. Never mutates operational stacks.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "eval" / "results"
SUMMARY = RESULTS / "phase-9e-completion-summary.json"


def run_step(label: str, argv: list[str]) -> dict:
    print(f"\n=== {label} ===", flush=True)
    proc = subprocess.run(argv, cwd=ROOT, check=False)
    return {"label": label, "argv": argv, "exit_code": proc.returncode}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hours", type=float, default=4.0, help="Forwarded to reliability runner")
    parser.add_argument("--preflight-seconds", type=int, default=900)
    parser.add_argument("--skip-failure", action="store_true")
    parser.add_argument("--skip-dr", action="store_true")
    parser.add_argument("--skip-reliability", action="store_true")
    parser.add_argument("--skip-long", action="store_true", help="Reliability preflight only")
    args = parser.parse_args()

    py = sys.executable
    steps = [
        run_step("security", [py, "scripts/run_phase_9e_security.py"]),
    ]
    if not args.skip_reliability:
        rel_argv = [
            py,
            "scripts/run_phase_9e_reliability.py",
            "--preflight-seconds",
            str(args.preflight_seconds),
            "--hours",
            str(args.hours),
        ]
        if args.skip_long:
            rel_argv.append("--skip-long")
        steps.append(run_step("reliability", rel_argv))
    if not args.skip_failure:
        steps.append(run_step("failure_recovery", [py, "scripts/run_phase_9e_failure_recovery.py"]))
    if not args.skip_dr:
        steps.append(run_step("disaster_recovery", [py, "scripts/run_phase_9e_disaster_recovery.py"]))

    summary = {
        "phase": "9E",
        "finished_at": datetime.now(timezone.utc).isoformat(),
        "steps": steps,
        "ok": all(s["exit_code"] == 0 for s in steps),
        "next_phase": "9F_not_started",
        "published": False,
    }
    RESULTS.mkdir(parents=True, exist_ok=True)
    SUMMARY.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=2))
    return 0 if summary["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
