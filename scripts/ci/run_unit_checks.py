#!/usr/bin/env python3
"""Tier A: unit / contract checks without live GPU or operational Docker mutation."""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def run(cmd: list[str], *, timeout: int = 600) -> dict:
    proc = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    return {
        "cmd": cmd,
        "ok": proc.returncode == 0,
        "exit_code": proc.returncode,
        "stdout_tail": (proc.stdout or "")[-2000:],
        "stderr_tail": (proc.stderr or "")[-2000:],
    }


def main() -> int:
    results = []
    results.append(run([sys.executable, "-m", "unittest", "tests.test_docker_resource_guard"]))
    calc = ROOT / "tests" / "phase-7b-4-commercial-calculator.py"
    if calc.is_file():
        results.append(run([sys.executable, str(calc)]))

    # Node contract suites that do not require Docker/GPU.
    node_tests = [
        "tests/phase-7a-adapters.test.cjs",
        "tests/phase-7b-3a-untrusted-text.test.cjs",
        "tests/phase-7b-3d-support-priority.test.cjs",
        "tests/phase-7b-3c-1-invoice-trust.test.cjs",
    ]
    for rel in node_tests:
        path = ROOT / rel
        if path.is_file():
            results.append(run(["node", "--test", str(path)], timeout=300))

    ok = all(item["ok"] for item in results)
    payload = {"ok": ok, "results": results}
    out = ROOT / "eval" / "results" / "phase-9d-unit-checks.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"ok": ok, "count": len(results), "failed": [r["cmd"] for r in results if not r["ok"]]}, indent=2))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
