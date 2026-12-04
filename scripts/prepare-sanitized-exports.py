"""Create sanitized copies of tracked files that contain personal mailbox identifiers.

Does not modify operational workflow exports used by the running installation.
"""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "release" / "sanitized-exports"

REPLACEMENTS = [
    (
        re.compile(r"Ibrahem Ali <[^>\n]+@gmail\.com>", re.IGNORECASE),
        "NEXUS OPS Operator <operator@example.com>",
    ),
    (
        re.compile(r"[A-Za-z0-9._%+-]+@gmail\.com", re.IGNORECASE),
        "operator-mailbox@example.com",
    ),
]

WORKFLOW_FILES = [
    "workflows/nexus-ops-email-intake-phase-5c-2.export.json",
    "workflows/nexus-ops-business-router-phase-5c-2.export.json",
    "workflows/nexus-ops-support-ticket-processing-phase-5c-2.export.json",
    "workflows/backups/phase-5c-2/email-intake.published.export.json",
    "workflows/backups/phase-5c-2/business-router.published.export.json",
]


def sanitize(text: str) -> str:
    for pattern, replacement in REPLACEMENTS:
        text = pattern.sub(replacement, text)
    return text


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    manifest = {
        "kind": "sanitized_export_set",
        "note": (
            "Copies for future public release packaging only. "
            "Do not import into the operational n8n instance. "
            "Originals are preserved. Sanitizing the working tree does not rewrite Git history."
        ),
        "files": [],
    }

    for rel in WORKFLOW_FILES:
        src = ROOT / rel
        original = src.read_text(encoding="utf-8")
        sanitized = sanitize(original)
        json.loads(sanitized)
        dest = OUT / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(sanitized, encoding="utf-8", newline="\n")
        manifest["files"].append(
            {
                "source": rel,
                "sanitized": str(dest.relative_to(ROOT)).replace("\\", "/"),
                "changed": sanitized != original,
                "gmail_remaining": len(re.findall(r"@gmail\.com", sanitized, flags=re.I)),
            }
        )

    src = ROOT / "docs/phase-5-completion.md"
    original = src.read_text(encoding="utf-8")
    sanitized = sanitize(original)
    dest = OUT / "docs/phase-5-completion.public.md"
    dest.parent.mkdir(parents=True, exist_ok=True)
    header = (
        "<!-- Public-release sanitized copy. Personal mailbox identifiers replaced "
        "with example.com placeholders. Original retained under docs/. -->\n\n"
    )
    dest.write_text(header + sanitized, encoding="utf-8", newline="\n")
    manifest["files"].append(
        {
            "source": "docs/phase-5-completion.md",
            "sanitized": str(dest.relative_to(ROOT)).replace("\\", "/"),
            "changed": sanitized != original,
            "gmail_remaining": len(re.findall(r"@gmail\.com", sanitized, flags=re.I)),
        }
    )

    (OUT / "MANIFEST.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
