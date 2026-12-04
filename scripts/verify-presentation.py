"""Static verification for professional repository presentation (no Docker)."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LINK_RE = re.compile(r"!\[[^\]]*\]\(([^)]+)\)|\[[^\]]+\]\(([^)]+)\)")

PUBLIC_FACING = [
    "README.md",
    "docs/README.md",
    "docs/architecture.md",
    "docs/deployment-guide.md",
    "docs/configuration-reference.md",
    "docs/operator-manual.md",
    "docs/troubleshooting-guide.md",
    "docs/security-deployment-checklist.md",
    "docs/engineering-handover.md",
    "docs/evaluation.md",
    "docs/backup-and-recovery.md",
    "docs/product/overview.md",
    "docs/product/publication-security.md",
    "docs/product/screenshot-specification.md",
    "docs/product/interface-presentation-review.md",
    "docs/product/walkthrough.md",
    "docs/product/media/README.md",
    "docs/engineering/README.md",
    "release/proposed-public/STRUCTURE.md",
]

REQUIRED_ASSETS = [
    "docs/product/media/nexus-ops-banner.svg",
    "docs/product/media/system-architecture.svg",
    "docs/product/media/business-automation-workflow.svg",
    "docs/product/media/human-approval-trust-boundary.svg",
    "docs/assets/screenshots/operations-overview.png",
    "docs/assets/screenshots/email-intelligence.png",
    "docs/assets/screenshots/finance-operations.png",
    "docs/assets/screenshots/sales-operations.png",
    "docs/assets/screenshots/customer-support.png",
    "docs/assets/screenshots/approval-workspace.png",
    "docs/assets/screenshots/operational-monitoring.png",
    "release/sanitized-exports/MANIFEST.json",
]

DISALLOWED = re.compile(
    r"(?i)\b(upwork|fiverr|recruiter|freelance|portfolio project|cv\b|resume\b|"
    r"job application|chatgpt|cursor agent|built to impress)\b"
)


def check_links(rel: str) -> list[str]:
    path = ROOT / rel
    if not path.exists():
        return [f"missing {rel}"]
    missing: list[str] = []
    text = path.read_text(encoding="utf-8")
    for match in LINK_RE.finditer(text):
        url = (match.group(1) or match.group(2) or "").strip()
        if not url or url.startswith(("http://", "https://", "mailto:", "#")):
            continue
        target = url.split("#", 1)[0]
        if not target:
            continue
        candidate = (path.parent / target).resolve()
        alt = (ROOT / target).resolve()
        if not candidate.exists() and not alt.exists():
            missing.append(f"{rel} -> {url}")
    return missing


def main() -> int:
    failures: list[str] = []
    for rel in PUBLIC_FACING + REQUIRED_ASSETS:
        if not (ROOT / rel).exists():
            failures.append(f"missing {rel}")

    for rel in PUBLIC_FACING:
        path = ROOT / rel
        if not path.exists():
            continue
        failures.extend(check_links(rel))
        text = path.read_text(encoding="utf-8")
        for match in DISALLOWED.finditer(text):
            failures.append(f"disallowed terminology in {rel}: {match.group(0)}")

    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    required_phrases = [
        "self-hosted business operations automation platform",
        "workflow orchestration",
        "local ai inference",
        "deterministic business rules",
        "human-controlled approvals",
    ]
    lowered = readme.lower()
    for phrase in required_phrases:
        if phrase not in lowered:
            failures.append(f"README missing required phrase: {phrase}")

    manifest = json.loads((ROOT / "release/sanitized-exports/MANIFEST.json").read_text(encoding="utf-8"))
    for item in manifest.get("files", []):
        if item.get("gmail_remaining", 1) != 0:
            failures.append(f"sanitized export still contains gmail: {item.get('sanitized')}")
        if not item.get("changed", False) and "phase-5" in item.get("source", ""):
            failures.append(f"expected sanitization change for {item.get('source')}")

    if (ROOT / "docs/portfolio").exists():
        failures.append("obsolete docs/portfolio directory still present")

    print(json.dumps({"ok": not failures, "failures": failures}, indent=2))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
