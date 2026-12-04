#!/usr/bin/env python3
"""Build sanitized Phase 9D release candidate (local only; no push)."""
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
OUT = ROOT / "release" / "phase-9d-candidate"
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
    "compose.ci-iq.yaml",
    "Dockerfile.n8n",
    "Dockerfile.espocrm",
]

INCLUDE_GLOBS = [
    ".github/workflows/**",
    "database/**",
    "custom-nodes/**",
    "dashboard/**",
    "docs/**",
    "scripts/**",
    "tests/**",
    "lib/**",
    "sample-data/**",
    "workflows/**",
    "release/phase-7c-release-manifest.json",
    "release/phase-9b-workflow-inventory.json",
    "release/phase-9b-bootstrap/**",
    "release/phase-9c-acceptance/**",
    "release/sanitized-exports/**",
    "eval/__init__.py",
    "eval/metrics.py",
    "eval/invoice_trust_boundary.cjs",
    "eval/datasets/commercial-assumptions.example.json",
    "eval/commercial/**",
    "eval/results/phase-7b-5-final-scorecard.json",
    "eval/results/phase-9b-*.json",
    "eval/results/phase-9c-acceptance-*.json",
    "eval/results/phase-9c-acceptance-*.xml",
    "eval/results/phase-9c-acceptance-*.html",
    "eval/results/phase-9c-operational-baseline-*.json",
    "eval/results/phase-9d-*.json",
    "eval/results/phase-9e-*.json",
    "eval/results/phase-9e-*.xml",
    "eval/results/phase-9e-*.html",
    "eval/results/phase-9e1-*.json",
    "eval/results/phase-9f-*.json",
    "eval/results/phase-9f-public-screenshots/**",
]


def iter_files() -> list[Path]:
    files: list[Path] = []
    for rel in INCLUDE_TOP:
        path = ROOT / rel
        if path.is_file():
            files.append(path)
    for pattern in INCLUDE_GLOBS:
        files.extend(ROOT.glob(pattern))
    dedup = []
    seen = set()
    for path in files:
        if not path.is_file():
            continue
        if any(part in {"node_modules", "dist", "__pycache__", ".git", "phase-9b-candidate", "phase-9d-candidate"} for part in path.parts):
            continue
        if path.name.endswith(".local.env") or (
            path.name.startswith(".env.") and path.name not in {".env.example", ".env.showcase"}
        ):
            continue
        rel = path.relative_to(ROOT)
        if rel in seen:
            continue
        seen.add(rel)
        dedup.append(path)
    return sorted(dedup, key=lambda p: str(p.relative_to(ROOT)).replace("\\", "/"))


def main() -> int:
    subprocess.run([sys.executable, str(ROOT / "scripts" / "bootstrap_n8n_workflows.py"), "prepare"], cwd=ROOT, check=False)
    if OUT.exists():
        shutil.rmtree(OUT)
    OUT.mkdir(parents=True)

    person_re = re.compile(r"Ibrahem Ali <[^>\n]+>", re.I)
    mailbox_re = re.compile(r"[A-Za-z0-9._%+-]+@gmail\.com", re.I)
    manifest_files = []
    for path in iter_files():
        rel = path.relative_to(ROOT)
        dest = OUT / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        raw = path.read_bytes()
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            dest.write_bytes(raw)
            digest = hashlib.sha256(raw).hexdigest()
            manifest_files.append({"path": str(rel).replace("\\", "/"), "sha256": digest, "personal_mail_hits": 0})
            continue
        if path.suffix.lower() == ".json" and ("workflows" in rel.parts or "bootstrap" in rel.parts):
            text = person_re.sub("NEXUS OPS Operator <operator@example.com>", text)
            text = mailbox_re.sub("operator-mailbox@example.com", text)
        dest.write_text(text, encoding="utf-8", newline="\n")
        raw = dest.read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        hits = len(PERSONAL_MAIL_RE.findall(text))
        manifest_files.append({"path": str(rel).replace("\\", "/"), "sha256": digest, "personal_mail_hits": hits})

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

    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    report = {
        "kind": "phase_9e_release_candidate",
        "created_at": datetime.now(timezone.utc).isoformat(),
        "source_commit": head,
        "output": str(OUT.relative_to(ROOT)).replace("\\", "/"),
        "file_count": len(manifest_files),
        "personal_mail_remaining_in_candidate": remaining,
        "publication_pushed": False,
        "github_hosted_verification_passed": False,
        "includes_ci_workflows": True,
        "includes_phase_9e_evidence": True,
        "includes_phase_9e1_openssl_remediation": True,
        "disclosures": {
            "production_ready": False,
            "sustained_reliability_qualification": "incomplete",
            "full_stack_disaster_recovery_qualification": "incomplete",
            "openssl_cves_cleared": ["CVE-2026-107494", "CVE-2026-124709"],
            "residual_trivy_high_rows_documented": 47,
        },
        "files": manifest_files,
    }
    (OUT / "PHASE-9D-MANIFEST.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    (OUT / "PHASE-9E-MANIFEST.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    candidate = {
        "ok": len(remaining) == 0,
        "output": report["output"],
        "file_count": report["file_count"],
        "personal_mail_remaining_in_candidate": remaining,
        "source_commit": head,
        "github_hosted_verification_passed": False,
        "kind": "phase_9e_release_candidate",
        "disclosures": report["disclosures"],
    }
    (ROOT / "eval" / "results" / "phase-9d-release-candidate.json").write_text(
        json.dumps(candidate, indent=2) + "\n", encoding="utf-8"
    )
    (ROOT / "eval" / "results" / "phase-9e-release-candidate.json").write_text(
        json.dumps(candidate, indent=2) + "\n", encoding="utf-8"
    )
    print(json.dumps({"ok": len(remaining) == 0, "output": report["output"], "personal_mail_remaining": remaining}, indent=2))
    return 0 if not remaining else 1


if __name__ == "__main__":
    raise SystemExit(main())
