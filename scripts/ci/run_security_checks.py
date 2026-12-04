#!/usr/bin/env python3
"""Security / sanitization checks for CI (tree scan; no operational Docker logs)."""
from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

SECRET_MARKERS = re.compile(
    rb"(-----BEGIN (?:RSA |OPENSSH |EC )?PRIVATE KEY-----|"
    rb"\bgh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{65,}|"
    rb"(?<!\d)\d{8,13}:[A-Za-z0-9_-]{35}(?![A-Za-z0-9_-]))"
)
PERSONAL_MAIL = re.compile(rb"ibrahemali\d*@gmail\.com", re.I)
HOME_PATH = re.compile(rb"[A-Za-z]:\\\\Users\\\\(?!pc\b)[^\\\n]+| /home/(?!runner\b)[a-z0-9_-]+/", re.I)
ALLOW_SUFFIXES = {".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".woff", ".woff2", ".ico"}
SKIP_DIRS = {"node_modules", ".git", "dist", "__pycache__", ".venv", "venv", "phase-9b-candidate"}


def iter_files():
    for path in ROOT.rglob("*"):
        if not path.is_file():
            continue
        if any(part in SKIP_DIRS for part in path.parts):
            continue
        if path.suffix.lower() in ALLOW_SUFFIXES:
            continue
        if path.stat().st_size > 2_000_000:
            continue
        yield path


def scan_tree() -> dict:
    findings = []
    scanned = 0
    for path in iter_files():
        scanned += 1
        try:
            data = path.read_bytes()
        except OSError:
            continue
        hits = []
        if SECRET_MARKERS.search(data):
            hits.append("secret_marker")
        if PERSONAL_MAIL.search(data):
            hits.append("personal_mail")
        # Home paths in docs discussing Windows hosts are noisy; only flag outside docs/eval.
        rel = str(path.relative_to(ROOT)).replace("\\", "/")
        if HOME_PATH.search(data) and not rel.startswith(("docs/", "eval/results/", "release/phase-9b-candidate/")):
            hits.append("home_path")
        if hits:
            findings.append({"path": rel, "types": hits})
    return {"scanned_files": scanned, "findings": findings}


def audit_git_blobs() -> dict:
    script = ROOT / "scripts" / "audit-git-secrets.py"
    if not script.is_file():
        return {"ok": True, "skipped": True}
    proc = subprocess.run(
        [sys.executable, str(script)],
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=180,
    )
    # Script may print JSON or text; treat non-zero as fail unless only configured-secret absence.
    return {
        "ok": proc.returncode == 0,
        "exit_code": proc.returncode,
        "stdout_tail": (proc.stdout or "")[-1500:],
        "stderr_tail": (proc.stderr or "")[-800:],
    }


def workflow_permissions_check() -> dict:
    """Ensure GitHub Actions workflows declare least-privilege permissions."""
    wf_dir = ROOT / ".github" / "workflows"
    issues = []
    if not wf_dir.is_dir():
        return {"ok": False, "issues": ["missing .github/workflows"]}
    for path in sorted(wf_dir.glob("*.yml")) + sorted(wf_dir.glob("*.yaml")):
        text = path.read_text(encoding="utf-8")
        if "permissions:" not in text:
            issues.append(f"{path.name}: missing top-level permissions block")
        if "contents: write" in text and "pull-requests: write" in text:
            # not automatically wrong, but flag broad writes
            if "id-token: write" in text and "contents: write" in text:
                issues.append(f"{path.name}: broad write permissions present — review required")
        if "pull_request_target" in text:
            issues.append(f"{path.name}: pull_request_target is disallowed for this repository")
    return {"ok": len(issues) == 0, "issues": issues}


def advisory_npm_audit() -> dict:
    """Run dashboard npm audit; findings are recorded, do not fail the job by themselves."""
    dashboard = ROOT / "dashboard"
    if not (dashboard / "package.json").is_file():
        return {"ok": True, "skipped": True, "reason": "no dashboard/package.json"}
    npm = shutil.which("npm") or shutil.which("npm.cmd")
    if not npm:
        return {"ok": True, "skipped": True, "reason": "npm_not_on_path"}
    proc = subprocess.run(
        [npm, "audit", "--json"],
        cwd=dashboard,
        capture_output=True,
        text=True,
        timeout=180,
    )
    raw = (proc.stdout or "").strip()
    summary: dict = {"exit_code": proc.returncode}
    try:
        data = json.loads(raw) if raw else {}
        vulns = data.get("metadata", {}).get("vulnerabilities", {})
        summary["vulnerabilities"] = vulns
        summary["advisory"] = True
        summary["policy"] = "advisory_recorded_not_auto_fail"
    except json.JSONDecodeError:
        summary["parse_error"] = True
        summary["stdout_tail"] = raw[-800:]
    summary["stderr_tail"] = (proc.stderr or "")[-400:]
    return summary


def advisory_pip_audit() -> dict:
    req = ROOT / "dashboard" / "requirements.txt"
    if not req.is_file():
        return {"ok": True, "skipped": True}
    # Prefer pip-audit when installed; otherwise record skip (CI may install it).
    proc = subprocess.run(
        [sys.executable, "-m", "pip_audit", "-r", str(req), "--format", "json"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=180,
    )
    if proc.returncode == 2 or "No module named" in (proc.stderr or ""):
        return {
            "ok": True,
            "skipped": True,
            "reason": "pip_audit_not_installed",
            "policy": "advisory_install_in_ci_when_available",
        }
    return {
        "exit_code": proc.returncode,
        "advisory": True,
        "policy": "advisory_recorded_not_auto_fail",
        "stdout_tail": (proc.stdout or "")[-1200:],
        "stderr_tail": (proc.stderr or "")[-400:],
    }


def main() -> int:
    tree = scan_tree()
    # Filter known-safe exceptions documented in phase-9d docs (lab domains already excluded).
    critical = [f for f in tree["findings"] if "secret_marker" in f["types"] or "personal_mail" in f["types"]]
    perms = workflow_permissions_check()
    git_audit = audit_git_blobs()
    npm_audit = advisory_npm_audit()
    pip_audit = advisory_pip_audit()
    ok = len(critical) == 0 and perms["ok"]
    # Git blob audit is advisory in CI when local .env is absent; still surface exit code.
    payload = {
        "ok": ok,
        "severity": {
            "critical_findings_block": "secret_marker or personal_mail hits fail the job",
            "high": "dependency/container scanners are advisory unless CRITICAL CVE policy is configured",
            "container_scan": "Trivy in CI is advisory; CRITICAL findings are surfaced in job summary and artifacts, not silently dropped",
            "exceptions": [
                "Synthetic @example.invalid / @nexus-demo.lab fixture addresses",
                "Documented CHANGE_ME_ placeholders in .env.example",
                "home_path hits in packaging/audit helper scripts (documented, non-blocking)",
            ],
        },
        "tree_scan": {"scanned_files": tree["scanned_files"], "critical": critical, "all_findings": tree["findings"]},
        "workflow_permissions": perms,
        "git_blob_audit": git_audit,
        "dependency_advisories": {"npm_audit": npm_audit, "pip_audit": pip_audit},
        "container_advisories": {
            "source": "ci-verify.yml trivy job (when executed on GitHub)",
            "local_status": "not_executed_in_this_script",
        },
    }
    out = ROOT / "eval" / "results" / "phase-9d-security-checks.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"ok": ok, "critical": critical, "permission_issues": perms["issues"]}, indent=2))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
