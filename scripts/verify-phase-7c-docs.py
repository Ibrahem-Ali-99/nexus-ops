"""Static verification for Phase 7C documentation packaging (no Docker)."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCS = [
    "docs/README.md",
    "docs/deployment-guide.md",
    "docs/configuration-reference.md",
    "docs/operator-manual.md",
    "docs/troubleshooting-guide.md",
    "docs/security-deployment-checklist.md",
    "docs/engineering-handover.md",
    "docs/phase-7c-deployment-signoff.md",
]
LINK_RE = re.compile(r"\[([^\]]+)\]\(([^)]+)\)")
SECRET_RE = re.compile(
    r"(?i)(sk-[A-Za-z0-9]{10,}|ghp_[A-Za-z0-9]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|"
    r"BEGIN (?:RSA |OPENSSH )?PRIVATE KEY|"
    r"N8N_ENCRYPTION_KEY\s*=\s*[A-Za-z0-9+/=]{20,})"
)


def main() -> int:
    failures: list[str] = []
    checked = 0
    for rel in DOCS:
        path = ROOT / rel
        if not path.exists():
            failures.append(f"missing doc {rel}")
            continue
        text = path.read_text(encoding="utf-8")
        for match in LINK_RE.finditer(text):
            url = match.group(2).strip()
            if url.startswith(("http://", "https://", "mailto:")) or url.startswith("#"):
                continue
            target_path = url.split("#", 1)[0]
            if not target_path:
                continue
            checked += 1
            candidate = (path.parent / target_path).resolve()
            alt = (ROOT / target_path).resolve()
            if not candidate.exists() and not alt.exists():
                failures.append(f"broken link in {rel}: {url}")

        if SECRET_RE.search(text):
            failures.append(f"possible secret material in {rel}")

    manifest_path = ROOT / "release/phase-7c-release-manifest.json"
    if not manifest_path.exists():
        failures.append("missing release manifest")
    else:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        if SECRET_RE.search(manifest_path.read_text(encoding="utf-8")):
            failures.append("possible secret material in release manifest")
        if manifest.get("migrations", {}).get("latest_version") != 59:
            failures.append("manifest migration version != 059")
        latest = ROOT / manifest["migrations"]["latest_file"]
        if not latest.exists():
            failures.append(f"missing migration file {latest}")
        for key, rel in (manifest.get("documentation") or {}).items():
            if not (ROOT / rel).exists():
                failures.append(f"manifest documentation missing {key}={rel}")
        compose = (ROOT / "compose.yaml").read_text(encoding="utf-8")
        if "postgres:18.7-alpine" not in compose:
            failures.append("compose postgres image mismatch vs expected 18.7-alpine")
        if "sha256:a61a8fd395dbb931cc8cb1b5da7a2510746575c87113fdc45b647ee59ef7f808" not in compose:
            failures.append("compose ollama digest mismatch")
        if "2.49.8" not in (ROOT / "Dockerfile.n8n").read_text(encoding="utf-8"):
            failures.append("Dockerfile.n8n version mismatch")

    # Ensure untracked local env is not staged expectation
    if (ROOT / ".integration-7b3e.local.env").exists():
        # informational only — must remain untracked
        pass

    print(json.dumps({"links_checked": checked, "failures": failures, "ok": not failures}, indent=2))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
