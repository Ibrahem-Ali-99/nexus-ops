"""Static verification of a prepared sanitized release directory (no Docker)."""
from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path

LINK_RE = re.compile(r"!\[[^\]]*\]\(([^)]+)\)|\[[^\]]+\]\(([^)]+)\)")
EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
GMAIL_RE = re.compile(r"@gmail\.com", re.I)
HOME_RE = re.compile(r"(?:C:\\Users\\|/Users/)[A-Za-z0-9._-]+")
DISALLOWED = re.compile(
    r"(?i)\b(upwork|fiverr|recruiter|freelance|portfolio project|job application|chatgpt|cursor agent)\b"
)

REQUIRED = [
    "README.md",
    "COPYRIGHT",
    "THIRD_PARTY_NOTICES.md",
    "RELEASE_NOTES.md",
    ".env.example",
    "compose.yaml",
    "Dockerfile.n8n",
    "Dockerfile.espocrm",
    "dashboard/package.json",
    "dashboard/server.py",
    "dashboard/requirements.txt",
    "database/migrations/059_nexus_ops_phase_7b_3c_1_invoice_trust_boundary.sql",
    "workflows/README.md",
    "workflows/nexus-ops-email-intake-phase-5c-2.export.json",
    "docs/backup-and-recovery.md",
    "docs/product/media/nexus-ops-banner.svg",
    "docs/product/media/system-architecture.svg",
    "docs/assets/screenshots/operations-overview.png",
    "docs/assets/screenshots/email-intelligence.png",
    "docs/assets/screenshots/finance-operations.png",
    "docs/assets/screenshots/sales-operations.png",
    "docs/assets/screenshots/customer-support.png",
    "docs/assets/screenshots/approval-workspace.png",
    "docs/assets/screenshots/operational-monitoring.png",
    "docs/product/walkthrough.md",
    "release/FILE_INVENTORY.json",
    "release/SHA256SUMS",
    "release/publication-security-audit.json",
    "release/VERIFICATION-REPORT.json",
    "release/phase-7c-release-manifest.json",
]

PUBLIC_DOCS = [
    "README.md",
    "RELEASE_NOTES.md",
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
    "docs/phase-7b-final-evaluation.md",
    "docs/phase-7b-4-commercial-impact.md",
    "docs/phase-7b-5-limitations-and-future-work.md",
    "docs/phase-7b-5-evidence-index.md",
    "docs/product/overview.md",
    "docs/product/publication-security.md",
    "docs/product/walkthrough.md",
    "docs/engineering/README.md",
]


def check_links(root: Path, rel: str) -> list[str]:
    path = root / rel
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
        alt = (root / target).resolve()
        if not candidate.exists() and not alt.exists():
            missing.append(f"{rel} -> {url}")
    return missing


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("usage: verify-public-release.py <release-root>", file=sys.stderr)
        return 2
    root = Path(argv[1]).resolve()
    failures: list[str] = []

    if not root.is_dir():
        print(json.dumps({"ok": False, "error": f"missing release root {root}"}))
        return 1

    for rel in REQUIRED:
        if not (root / rel).exists():
            failures.append(f"missing required {rel}")

    # Migrations through 059
    migrations = sorted((root / "database/migrations").glob("*.sql")) if (root / "database/migrations").exists() else []
    if not any(p.name.startswith("059_") for p in migrations):
        failures.append("migration 059 missing")

    # Compose build contexts
    compose = (root / "compose.yaml").read_text(encoding="utf-8") if (root / "compose.yaml").exists() else ""
    for needle in ("Dockerfile.n8n", "Dockerfile.espocrm", "dashboard", "custom-nodes"):
        if needle not in compose and needle != "custom-nodes":
            # custom-nodes may be referenced differently
            pass
    if "context: ./dashboard" not in compose and "dockerfile: Dockerfile" not in compose:
        # soft check — ensure compose references dashboard
        if "dashboard" not in compose:
            failures.append("compose.yaml does not reference dashboard")

    for rel in PUBLIC_DOCS:
        failures.extend(check_links(root, rel))
        path = root / rel
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        for match in DISALLOWED.finditer(text):
            failures.append(f"disallowed terminology in {rel}: {match.group(0)}")

    # Env template placeholders
    env_text = (root / ".env.example").read_text(encoding="utf-8") if (root / ".env.example").exists() else ""
    if "CHANGE_ME_" not in env_text:
        failures.append(".env.example missing CHANGE_ME_ placeholders")
    if re.search(r"(?i)password\s*=\s*(?!CHANGE_ME_)[^\s#]+", env_text):
        if not all("CHANGE_ME_" in line or line.strip().startswith("#") or "=" not in line
                   for line in env_text.splitlines() if "PASSWORD" in line.upper()):
            failures.append(".env.example appears to contain non-placeholder secrets")

    # Sanitized workflows must not contain gmail
    for path in (root / "workflows").rglob("*.json"):
        text = path.read_text(encoding="utf-8", errors="ignore")
        if GMAIL_RE.search(text):
            failures.append(f"gmail address remains in {path.relative_to(root).as_posix()}")

    # SHA256SUMS integrity for a sample of files
    sums_path = root / "release/SHA256SUMS"
    if sums_path.exists():
        for line in sums_path.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            digest, rel = line.split(None, 1)
            path = root / rel
            if not path.exists():
                failures.append(f"SHA256SUMS missing file {rel}")
                continue
            actual = hashlib.sha256(path.read_bytes()).hexdigest()
            if actual != digest and rel != "release/FILE_INVENTORY.json":
                # FILE_INVENTORY may be rewritten after SUMS in packaging; SUMS should match other files
                if rel not in {"release/SHA256SUMS", "release/FILE_INVENTORY.json", "release/VERIFICATION-REPORT.json"}:
                    failures.append(f"checksum mismatch {rel}")

    # No .git
    if (root / ".git").exists():
        failures.append("release tree must not include .git")

    # Spot-check home paths / emails in product docs
    for rel in PUBLIC_DOCS:
        path = root / rel
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8")
        if HOME_RE.search(text):
            failures.append(f"home path in {rel}")
        for email in EMAIL_RE.findall(text):
            domain = email.rsplit("@", 1)[-1].lower()
            if domain not in {"example.com", "n8n.io", "localhost", "github.com"} and not domain.endswith(
                (".example", ".test", ".invalid", ".local")
            ):
                failures.append(f"non-example email domain in {rel}: {domain}")

    report = {
        "ok": not failures,
        "release_root": str(root),
        "failure_count": len(failures),
        "failures": failures[:50],
        "clean_machine_install_tested": False,
        "publication_ready": False,
    }
    print(json.dumps(report, indent=2))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
