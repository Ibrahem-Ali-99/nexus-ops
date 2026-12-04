#!/usr/bin/env python3
"""Tier A: static validation for Python, JS/TS build inputs, compose, and docs."""
from __future__ import annotations

import ast
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def check_python_compile() -> list[str]:
    failures: list[str] = []
    for path in sorted((ROOT / "scripts").rglob("*.py")) + sorted((ROOT / "tests").rglob("*.py")) + sorted((ROOT / "dashboard").rglob("*.py")):
        if any(part in {"node_modules", "__pycache__", ".venv"} for part in path.parts):
            continue
        try:
            source = path.read_text(encoding="utf-8")
            compile(source, str(path), "exec")
            ast.parse(source)
        except SyntaxError as exc:
            failures.append(f"{path.relative_to(ROOT)}: {exc}")
    return failures


def check_compose() -> list[str]:
    failures: list[str] = []
    for name in ("compose.yaml", "compose.greenfield-9b.yaml", "compose.ci-iq.yaml"):
        path = ROOT / name
        if not path.is_file():
            failures.append(f"missing {name}")
            continue
        proc = subprocess.run(
            ["docker", "compose", "-f", str(path), "config", "--quiet"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            # compose.ci-iq requires env vars; supply dummy env for parse
            env={
                **os.environ,
                "POSTGRES_USER": "u",
                "POSTGRES_PASSWORD": "p",
                "POSTGRES_DB": "n8n",
                "POSTGRES_NON_ROOT_USER": "n8n",
                "POSTGRES_NON_ROOT_PASSWORD": "p",
                "N8N_ENCRYPTION_KEY": "0" * 64,
                "ESPOCRM_DB_ROOT_PASSWORD": "p",
                "ESPOCRM_DB_PASSWORD": "p",
                "ESPOCRM_ADMIN_PASSWORD": "p",
            },
        )
        if proc.returncode != 0:
            failures.append(f"{name}: {(proc.stderr or proc.stdout)[-400:]}")
    return failures


def check_workflow_json() -> list[str]:
    failures: list[str] = []
    roots = [
        ROOT / "release" / "phase-9b-bootstrap" / "workflows",
        ROOT / "release" / "phase-9c-acceptance" / "workflows",
    ]
    for base in roots:
        if not base.is_dir():
            continue
        for path in sorted(base.glob("*.json")):
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
            except json.JSONDecodeError as exc:
                failures.append(f"{path.name}: invalid JSON ({exc})")
                continue
            if not isinstance(data, dict) or "nodes" not in data or "connections" not in data:
                failures.append(f"{path.name}: missing nodes/connections")
            if "id" not in data:
                failures.append(f"{path.name}: missing id")
    return failures


def check_docs_verifier() -> list[str]:
    script = ROOT / "scripts" / "verify-phase-7c-docs.py"
    if not script.is_file():
        return []
    proc = subprocess.run([sys.executable, str(script)], cwd=ROOT, capture_output=True, text=True)
    if proc.returncode != 0:
        return [f"verify-phase-7c-docs.py failed: {(proc.stderr or proc.stdout)[-500:]}"]
    return []


def main() -> int:
    report = {
        "python_compile": check_python_compile(),
        "compose_config": check_compose(),
        "workflow_json": check_workflow_json(),
        "docs": check_docs_verifier(),
    }
    ok = all(len(v) == 0 for v in report.values())
    print(json.dumps({"ok": ok, "failures": report}, indent=2))
    out = ROOT / "eval" / "results" / "phase-9d-static-checks.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps({"ok": ok, "failures": report}, indent=2) + "\n", encoding="utf-8")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
