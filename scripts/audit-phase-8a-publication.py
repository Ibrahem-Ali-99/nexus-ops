"""Non-destructive Phase 8A publication safety scan (no Docker, no secret printing)."""
from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

EMAIL_RE = re.compile(rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
HOME_PATH_RE = re.compile(rb"(?:C:\\Users\\|/Users/)([A-Za-z0-9._-]+)")
SECRET_MARKER_RE = re.compile(
    rb"-----BEGIN (?:RSA |DSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----|"
    rb"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{40,})\b|"
    rb"(?<!\d)\d{7,13}:[A-Za-z0-9_-]{35}(?![A-Za-z0-9_-])|"
    rb"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b|"
    rb"N8N_ENCRYPTION_KEY\s*=\s*(?!CHANGE_ME_)[A-Za-z0-9+/=]{20,}"
)
ALLOW_EMAIL_DOMAINS = {
    b"example.com",
    b"n8n.io",
    b"localhost",
    b"docker.com",
    b"github.com",
    b"espocrm.local",
    b"test.local",
}
SCAN_SUFFIXES = {
    ".md",
    ".py",
    ".ps1",
    ".sh",
    ".json",
    ".yml",
    ".yaml",
    ".ts",
    ".js",
    ".cjs",
    ".mjs",
    ".sql",
    ".txt",
    ".csv",
    ".html",
    ".svg",
}


def tracked_files() -> list[str]:
    out = subprocess.check_output(["git", "ls-files"], cwd=ROOT, text=True)
    return [line for line in out.splitlines() if line]


def domain_of(email: bytes) -> bytes:
    return email.rsplit(b"@", 1)[-1].lower()


def sanitize_email(email: bytes) -> str:
    local, _, domain = email.partition(b"@")
    return f"<redacted-local>@{domain.decode('utf-8', 'ignore')}"


def main() -> int:
    files = tracked_files()
    findings: dict[str, list[dict]] = {
        "personal_or_non_example_emails": [],
        "user_home_paths": [],
        "secret_markers": [],
        "suspicious_filenames": [],
        "gitignore_gaps_observed": [],
    }

    for rel in files:
        lower = rel.lower()
        if any(
            token in lower
            for token in (
                ".env",
                "operator-password",
                "encryption",
                ".pem",
                "id_rsa",
                "release-backup",
                ".dump",
            )
        ):
            if rel.endswith(".example") or "example" in lower or rel.endswith(".md"):
                continue
            if "phase-7a-backup" in lower or "release-backup.py" in lower:
                continue
            findings["suspicious_filenames"].append({"path": rel, "reason": "filename_heuristic"})

    for rel in files:
        path = ROOT / rel
        if path.suffix.lower() not in SCAN_SUFFIXES and path.name not in {
            ".gitignore",
            "Dockerfile.n8n",
            "Dockerfile.espocrm",
            "compose.yaml",
        }:
            continue
        try:
            data = path.read_bytes()
        except OSError:
            continue
        if len(data) > 3_000_000:
            continue

        for match in EMAIL_RE.finditer(data):
            email = match.group(0)
            if domain_of(email) in ALLOW_EMAIL_DOMAINS:
                continue
            if email.lower().endswith(b"@example.com"):
                continue
            findings["personal_or_non_example_emails"].append(
                {
                    "path": rel,
                    "sanitized": sanitize_email(email),
                    "note": "Non-example email in tracked content; review before public publication",
                }
            )

        if HOME_PATH_RE.search(data):
            findings["user_home_paths"].append(
                {
                    "path": rel,
                    "note": "User home directory path pattern detected; sanitize before publication if personal",
                }
            )

        if SECRET_MARKER_RE.search(data):
            findings["secret_markers"].append(
                {
                    "path": rel,
                    "note": "Secret-like marker detected; inspect manually before publication",
                }
            )

    # Deduplicate by path+sanitized
    for key, rows in findings.items():
        seen: set[str] = set()
        unique: list[dict] = []
        for row in rows:
            token = row.get("path", "") + "|" + row.get("sanitized", row.get("reason", row.get("note", "")))
            if token in seen:
                continue
            seen.add(token)
            unique.append(row)
        findings[key] = unique

    gitignore = (ROOT / ".gitignore").read_text(encoding="utf-8")
    for required in (".env", ".dashboard-local/", ".release-backups/"):
        if required not in gitignore:
            findings["gitignore_gaps_observed"].append({"missing_pattern": required})

    # Untracked sensitive local files (names only)
    untracked_sensitive = []
    status = subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT, text=True)
    for line in status.splitlines():
        name = line[3:].strip()
        if any(x in name.lower() for x in (".env", "password", "secret", "backup")):
            untracked_sensitive.append(name)

    report = {
        "phase": "8A",
        "kind": "publication_security_audit_static",
        "tracked_file_count": len(files),
        "publication_blocked_until_explicit_approval": True,
        "findings": findings,
        "untracked_sensitive_names": untracked_sensitive,
        "summary": {
            "non_example_email_files": len({r["path"] for r in findings["personal_or_non_example_emails"]}),
            "home_path_files": len(findings["user_home_paths"]),
            "secret_marker_files": len(findings["secret_markers"]),
            "suspicious_filenames": len(findings["suspicious_filenames"]),
        },
    }
    out = ROOT / "docs/product/publication-security-audit.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"wrote": str(out.relative_to(ROOT)).replace("\\", "/"), "summary": report["summary"]}, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
