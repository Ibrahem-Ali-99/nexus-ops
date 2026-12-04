#!/usr/bin/env python3
"""Comprehensive secret / PII / infrastructure sanitization scan for Phase 9F fixtures + source."""

from __future__ import annotations

import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TARGETS = [
    ROOT / "dashboard" / "public" / "showcase-data",
    ROOT / "dashboard" / "src" / "showcase.ts",
    ROOT / "dashboard" / "src" / "main.tsx",
    ROOT / "dashboard" / "public" / "_headers",
    ROOT / "docs" / "phase-9f-public-showcase.md",
]
RESULTS = ROOT / "eval" / "results" / "phase-9f-sanitization-scan.json"

PATTERNS = [
    ("secret_password_assignment", re.compile(r"(?i)\b(password|passwd|secret|token|api[_-]?key)\s*[:=]\s*['\"]?[^\s'\"]{8,}")),
    ("bearer_token", re.compile(r"(?i)\bbearer\s+[a-z0-9\-._~+/]+=*")),
    ("db_url", re.compile(r"(?i)\b(postgres(?:ql)?|mysql|mongodb|redis)://\S+")),
    ("private_key_block", re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----")),
    ("loopback_dashboard_port", re.compile(r"\b127\.0\.0\.1:57\d{2}\b")),
    ("loopback_ops_port", re.compile(r"\b127\.0\.0\.1:56\d{2}\b")),
    ("docker_internal_host", re.compile(r"(?i)\b(?:postgres|n8n|ollama|espocrm)(?::\d+)?\b(?!\.example)")),
    ("windows_path", re.compile(r"[A-Za-z]:\\(?:Users|NEXUS OPS|Program)[^\"'\s]*")),
    ("unix_home_path", re.compile(r"/(?:home|Users)/[A-Za-z0-9._-]+")),
    ("email_address", re.compile(r"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b")),
    ("phone_number", re.compile(r"\b(?:\+?\d{1,3}[\s-]?)?(?:\(?\d{3}\)?[\s-]?\d{3}[\s-]?\d{4})\b")),
    ("operator_password_file", re.compile(r"(?i)operator-password\.txt")),
    ("cloudflare_token", re.compile(r"(?i)\b(cf[_-]?api[_-]?(token|key)|cloudflare[_-]?api)\b\s*[:=]")),
]


def iter_files() -> list[Path]:
    files: list[Path] = []
    for target in TARGETS:
        if target.is_dir():
            files.extend(p for p in target.rglob("*") if p.is_file())
        elif target.is_file():
            files.append(target)
    return files


def main() -> int:
    findings: list[dict] = []
    allowlisted_emails = {"operator@showcase.example", "correspondent@showcase.example"}
    # Hostish words appear in workflow titles as sanitized labels; only flag when paired with connection form.
    soft_host_ok = re.compile(r"(?i)NEXUS OPS \||showcase|Precomputed|not_probed|Historical")

    scanned = 0
    for path in iter_files():
        if path.suffix.lower() not in {".json", ".ts", ".tsx", ".md", ".txt", ".html", ".css"} and path.name not in {"_headers", "_redirects"}:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        scanned += 1
        for name, pattern in PATTERNS:
            for match in pattern.finditer(text):
                value = match.group(0)
                if name == "email_address" and value.lower() in allowlisted_emails:
                    continue
                if name == "docker_internal_host":
                    # Allow display names in health fixtures / docs prose, not connection strings.
                    start = max(0, match.start() - 40)
                    end = min(len(text), match.end() + 40)
                    window = text[start:end]
                    if "://" not in window and "host" not in window.lower() and "password" not in window.lower():
                        continue
                if name == "phone_number" and re.fullmatch(r"\d{10,}", value.replace(" ", "").replace("-", "").replace("(", "").replace(")", "").replace("+", "")):
                    # Avoid flagging large integer record ids that look phone-like when punctuation-stripped poorly
                    if len(re.sub(r"\D", "", value)) >= 12:
                        continue
                findings.append({
                    "pattern": name,
                    "file": str(path.relative_to(ROOT)).replace("\\", "/"),
                    "match": value[:120],
                    "line": text.count("\n", 0, match.start()) + 1,
                })

    # Structural checks
    meta = json.loads((ROOT / "dashboard/public/showcase-data/meta.json").read_text(encoding="utf-8"))
    manifest = json.loads((ROOT / "dashboard/public/showcase-data/manifest.json").read_text(encoding="utf-8"))
    structural = {
        "live_ai_workflows_false": meta.get("source", {}).get("live_ai_workflows") is False,
        "disclosure_present": "precomputed" in str(meta.get("disclosure", "")).lower(),
        "route_count": len(manifest.get("routes") or {}),
        "github_links_https": all(str((meta.get("links") or {}).get(k, "")).startswith("https://github.com/") for k in ("github", "ci", "acceptance")),
    }

    # Fail hard only on high-risk classes
    hard = [f for f in findings if f["pattern"] in {
        "secret_password_assignment", "bearer_token", "db_url", "private_key_block",
        "loopback_dashboard_port", "loopback_ops_port", "operator_password_file", "cloudflare_token",
        "windows_path", "unix_home_path",
    }]
    # Emails that are not allowlisted are hard failures for public fixtures
    hard.extend(f for f in findings if f["pattern"] == "email_address")

    report = {
        "phase": "9F",
        "kind": "sanitization_scan",
        "generated_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "scanned_files": scanned,
        "ok": not hard and all(structural.values()) if isinstance(structural["route_count"], int) else False,
        "structural": structural,
        "hard_findings": hard,
        "soft_findings": [f for f in findings if f not in hard][:50],
        "hard_count": len(hard),
        "soft_count": len(findings) - len(hard),
    }
    # route_count truthiness: require > 0
    report["ok"] = (
        not hard
        and structural["live_ai_workflows_false"]
        and structural["disclosure_present"]
        and structural["github_links_https"]
        and structural["route_count"] > 0
    )
    RESULTS.parent.mkdir(parents=True, exist_ok=True)
    RESULTS.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({
        "ok": report["ok"],
        "scanned_files": scanned,
        "hard_count": report["hard_count"],
        "soft_count": report["soft_count"],
        "routes": structural["route_count"],
        "report": str(RESULTS),
    }, indent=2))
    if hard:
        for row in hard[:20]:
            print(f"HARD {row['pattern']} {row['file']}:{row['line']} {row['match']}", file=sys.stderr)
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
