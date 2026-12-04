#!/usr/bin/env python3
"""Phase 9D acceptance integration entrypoint with explicit provenance labels."""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HISTORICAL = ROOT / "eval" / "results" / "phase-9c-acceptance-results.json"
OUT = ROOT / "eval" / "results" / "phase-9d-acceptance-ci.json"


def summarize_historical() -> dict:
    if not HISTORICAL.is_file():
        return {"ok": False, "error": "missing phase-9c-acceptance-results.json"}
    data = json.loads(HISTORICAL.read_text(encoding="utf-8"))
    summary = data.get("summary") or {}
    return {
        "ok": True,
        "provenance": "historical_local_greenfield",
        "github_hosted": False,
        "correlation_id": data.get("correlation_id"),
        "summary": summary,
        "warning": "This artifact was generated outside GitHub-hosted runners unless separately reproduced.",
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--mode", choices=["historical", "infra", "logic", "full"], default="historical")
    parser.add_argument("--execution-class-label", default="github_hosted")
    args = parser.parse_args()

    if args.mode == "historical":
        payload = {
            "phase": "9D",
            "kind": "acceptance_ci_bridge",
            "mode": "historical",
            "historical": summarize_historical(),
        }
        OUT.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(payload, indent=2))
        # Historical publish is informational; does not fail CI.
        return 0

    env = os.environ.copy()
    env["NEXUS_OPS_CI_MODE"] = args.mode
    env["NEXUS_OPS_EXECUTION_CLASS"] = args.execution_class_label
    proc = subprocess.run(
        [
            sys.executable,
            str(ROOT / "scripts" / "run_phase_9c_acceptance.py"),
            "--mode",
            args.mode,
            "--execution-class-label",
            args.execution_class_label,
        ],
        cwd=ROOT,
        env=env,
    )
    payload = {
        "phase": "9D",
        "kind": "acceptance_ci_bridge",
        "mode": args.mode,
        "execution_class_label": args.execution_class_label,
        "exit_code": proc.returncode,
        "ok": proc.returncode == 0,
    }
    OUT.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(payload, indent=2))
    return proc.returncode


if __name__ == "__main__":
    raise SystemExit(main())
