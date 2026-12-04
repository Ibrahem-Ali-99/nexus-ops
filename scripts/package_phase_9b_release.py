"""Build a local Phase 9B distributable release candidate (no push)."""
from __future__ import annotations

import hashlib
import json
import re
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "release" / "phase-9b-candidate"
# Fail only on personal mailbox material, not documentation discussing Gmail/@gmail.com.
PERSONAL_MAIL_RE = re.compile(
    r"(ibrahemali\d*@gmail\.com|Ibrahem Ali <[^>\n]+@gmail\.com>)",
    re.I,
)

INCLUDE_TOP = [
    "README.md",
    "COPYRIGHT",
    "THIRD_PARTY_NOTICES.md",
    ".gitignore",
    ".env.example",
    "compose.yaml",
    "compose.greenfield-9b.yaml",
    "compose.greenfield-9b.cpu.yaml",
    "Dockerfile.n8n",
    "Dockerfile.espocrm",
]

INCLUDE_GLOBS = [
    "database/**",
    "custom-nodes/**",
    "dashboard/**",
    "docs/**",
    "scripts/**",
    "tests/**",
    "sample-data/**",
    "workflows/**",
    "release/phase-7c-release-manifest.json",
    "release/phase-9b-workflow-inventory.json",
    "release/phase-9b-bootstrap/**",
    "release/sanitized-exports/**",
    "eval/results/phase-7b-5-final-scorecard.json",
    "eval/results/phase-9b-*.json",
]


def iter_files() -> list[Path]:
    files: list[Path] = []
    for rel in INCLUDE_TOP:
        path = ROOT / rel
        if path.is_file():
            files.append(path)
    # Manual walk for globs without depending on glob library quirks
    for pattern in INCLUDE_GLOBS:
        if "**" in pattern or "*" in pattern:
            files.extend(ROOT.glob(pattern))
        else:
            path = ROOT / pattern
            if path.exists():
                files.append(path)
    dedup = []
    seen = set()
    for path in files:
        if not path.is_file():
            continue
        if any(part in {"node_modules", "dist", "__pycache__", ".git"} for part in path.parts):
            continue
        if path.name.endswith(".local.env"):
            continue
        rel = path.relative_to(ROOT)
        if rel in seen:
            continue
        seen.add(rel)
        dedup.append(path)
    return sorted(dedup, key=lambda p: str(p.relative_to(ROOT)).replace("\\", "/"))


def main() -> int:
    subprocess.run([sys.executable, str(ROOT / "scripts" / "bootstrap_n8n_workflows.py"), "prepare"], cwd=ROOT, check=True)
    if OUT.exists():
        shutil.rmtree(OUT)
    OUT.mkdir(parents=True)

    manifest_files = []
    gmail_hits = []
    person_re = re.compile(r"Ibrahem Ali <[^>\n]+>", re.I)
    mailbox_re = re.compile(r"[A-Za-z0-9._%+-]+@gmail\.com", re.I)

    for path in iter_files():
        rel = path.relative_to(ROOT)
        dest = OUT / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        raw = path.read_bytes()
        text: str | None
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            text = None
            dest.write_bytes(raw)
        else:
            if path.suffix.lower() == ".json" and ("workflows" in rel.parts or "bootstrap" in rel.parts):
                text = person_re.sub("NEXUS OPS Operator <operator@example.com>", text)
                text = mailbox_re.sub("operator-mailbox@example.com", text)
            dest.write_text(text, encoding="utf-8", newline="\n")
            raw = dest.read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        hits = len(PERSONAL_MAIL_RE.findall(text)) if text else 0
        if hits:
            gmail_hits.append(str(rel).replace("\\", "/"))
        manifest_files.append({"path": str(rel).replace("\\", "/"), "sha256": digest, "personal_mail_hits": hits})

    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    remaining = []
    for path in OUT.rglob("*"):
        if not path.is_file():
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        if PERSONAL_MAIL_RE.search(text):
            remaining.append(str(path.relative_to(OUT)).replace("\\", "/"))

    report = {
        "kind": "phase_9b_release_candidate",
        "created_at": datetime.now(timezone.utc).isoformat(),
        "source_commit": head,
        "output": str(OUT.relative_to(ROOT)).replace("\\", "/"),
        "file_count": len(manifest_files),
        "personal_mail_remaining_in_candidate": remaining,
        "publication_pushed": False,
        "independent_clean_host_qualification": False,
        "files": manifest_files,
    }
    (OUT / "PHASE-9B-MANIFEST.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    (ROOT / "eval" / "results" / "phase-9b-release-candidate.json").write_text(
        json.dumps(
            {
                "ok": len(remaining) == 0,
                "output": report["output"],
                "file_count": report["file_count"],
                "personal_mail_remaining_in_candidate": remaining,
                "source_commit": head,
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    print(json.dumps({"ok": len(remaining) == 0, "output": report["output"], "personal_mail_remaining": remaining}, indent=2))
    return 0 if not remaining else 1


if __name__ == "__main__":
    raise SystemExit(main())
