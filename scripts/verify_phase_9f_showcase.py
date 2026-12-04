#!/usr/bin/env python3
"""Local verification for Phase 9F showcase build + fixture safety."""

from __future__ import annotations

import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DASHBOARD = ROOT / "dashboard"
DIST = DASHBOARD / "dist"
DATA = DASHBOARD / "public" / "showcase-data"
RESULTS = ROOT / "eval" / "results"

SECRET_PATTERNS = [
    re.compile(r"(?i)password\s*[:=]\s*\S+"),
    re.compile(r"(?i)bearer\s+[a-z0-9\-._~+/]+=*"),
    re.compile(r"postgres(?:ql)?://\S+"),
    re.compile(r"(?i)api[_-]?key\s*[:=]\s*\S+"),
    re.compile(r"\b127\.0\.0\.1:57\d{2}\b"),
    re.compile(r"(?i)operator-password"),
]


def fail(checks: list[dict], name: str, detail: str) -> None:
    checks.append({"name": name, "ok": False, "detail": detail})


def ok(checks: list[dict], name: str, detail: str = "") -> None:
    checks.append({"name": name, "ok": True, "detail": detail})


def main() -> int:
    checks: list[dict] = []
    stamped = datetime.now(timezone.utc).replace(microsecond=0).isoformat()

    meta_path = DATA / "meta.json"
    manifest_path = DATA / "manifest.json"
    if not meta_path.is_file() or not manifest_path.is_file():
        fail(checks, "fixtures_present", "showcase-data meta/manifest missing; run export script first")
    else:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        ok(checks, "fixtures_present", f"routes={len(manifest.get('routes') or {})}")
        disclosure = str(meta.get("disclosure") or "")
        if "precomputed" in disclosure.lower() and "live ai" in disclosure.lower():
            ok(checks, "disclosure_meta", disclosure[:160])
        else:
            fail(checks, "disclosure_meta", "meta disclosure missing required phrasing")
        links = meta.get("links") or {}
        for key in ("github", "ci", "acceptance"):
            if str(links.get(key) or "").startswith("https://github.com/"):
                ok(checks, f"link_{key}", links[key])
            else:
                fail(checks, f"link_{key}", "missing public GitHub HTTPS link")
        if meta.get("source", {}).get("live_ai_workflows") is False:
            ok(checks, "live_ai_flag", "false")
        else:
            fail(checks, "live_ai_flag", "live_ai_workflows must be false")

    # Secret / infrastructure leakage scan on fixture JSON
    leaked = []
    if DATA.is_dir():
        for path in DATA.rglob("*.json"):
            text = path.read_text(encoding="utf-8")
            for pattern in SECRET_PATTERNS:
                if pattern.search(text):
                    leaked.append(f"{path.relative_to(ROOT)} :: {pattern.pattern}")
                    break
    if leaked:
        fail(checks, "fixture_sanitization", "; ".join(leaked[:8]))
    else:
        ok(checks, "fixture_sanitization", "no high-risk secret patterns in showcase-data")

    # Build
    build = subprocess.run(
        ["npm", "run", "build:showcase"],
        cwd=DASHBOARD,
        capture_output=True,
        text=True,
        shell=True,
    )
    if build.returncode != 0:
        fail(checks, "showcase_build", (build.stdout + build.stderr)[-2000:])
    else:
        ok(checks, "showcase_build", "npm run build:showcase")

    index = DIST / "index.html"
    if index.is_file():
        html = index.read_text(encoding="utf-8")
        ok(checks, "dist_index", str(index.relative_to(ROOT)))
        assets = list((DIST / "assets").glob("*.js")) if (DIST / "assets").is_dir() else []
        blob = "\n".join(path.read_text(encoding="utf-8", errors="ignore") for path in assets)
        for needle, name in (
            ("Precomputed showcase", "disclosure_ui"),
            ("does not execute live AI workflows", "disclosure_ui_live"),
            ("github.com/Ibrahem-Ali-99/nexus-ops", "github_link_bundle"),
        ):
            if needle in blob or needle in html:
                ok(checks, name, needle)
            else:
                fail(checks, name, f"missing {needle!r} in showcase bundle")
        if "VITE_SHOWCASE" in blob and '"1"' in blob or "showcase-data" in blob:
            ok(checks, "showcase_client_wired", "showcase-data client present")
        else:
            fail(checks, "showcase_client_wired", "fixture client markers missing from bundle")
    else:
        fail(checks, "dist_index", "dashboard/dist/index.html missing")

    for required in (
        DIST / "_headers",
        DIST / "_redirects",
        DIST / "showcase-data" / "manifest.json",
        DIST / "showcase-data" / "meta.json",
    ):
        if required.is_file():
            ok(checks, f"dist_{required.name}", str(required.relative_to(ROOT)))
        else:
            fail(checks, f"dist_{required.name}", f"missing {required}")

    headers = (DIST / "_headers").read_text(encoding="utf-8") if (DIST / "_headers").is_file() else ""
    for header in ("Content-Security-Policy", "X-Frame-Options", "X-Content-Type-Options"):
        if header in headers:
            ok(checks, f"header_{header}", "present")
        else:
            fail(checks, f"header_{header}", "missing from dist/_headers")

    docs = [
        ROOT / "docs" / "phase-9f-public-showcase.md",
        ROOT / "docs" / "phase-9f-supervised-walkthrough.md",
        ROOT / "docs" / "superpowers" / "specs" / "2026-12-04-phase-9f-showcase-design.md",
    ]
    for doc in docs:
        if doc.is_file():
            ok(checks, f"doc_{doc.name}", str(doc.relative_to(ROOT)))
        else:
            fail(checks, f"doc_{doc.name}", "missing")

    passed = sum(1 for row in checks if row["ok"])
    failed = [row for row in checks if not row["ok"]]
    report = {
        "phase": "9F",
        "kind": "showcase_verification",
        "generated_at": stamped,
        "ok": not failed,
        "passed": passed,
        "failed": len(failed),
        "checks": checks,
        "public_deploy_authorized": False,
        "note": "Local verification only. Public deployment and external account changes require explicit authorization.",
    }
    RESULTS.mkdir(parents=True, exist_ok=True)
    out = RESULTS / "phase-9f-showcase-verification.json"
    out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"ok": report["ok"], "passed": passed, "failed": len(failed), "report": str(out)}, indent=2))
    if failed:
        for row in failed:
            print(f"FAIL {row['name']}: {row['detail']}", file=sys.stderr)
    return 0 if not failed else 1


if __name__ == "__main__":
    raise SystemExit(main())
