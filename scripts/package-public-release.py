"""Build a standalone sanitized release directory outside the private repository.

Uses an explicit allowlist. Does not copy .git, secrets, backup bundles, or
unsanitized personal-mailbox workflow exports. Does not create remotes or push.
"""
from __future__ import annotations

import hashlib
import json
import re
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_OUT = ROOT.parent / "nexus-ops-release"

SKIP_DIR_NAMES = {
    "node_modules",
    "dist",
    "__pycache__",
    ".pytest_cache",
    ".venv",
    "venv",
    ".git",
    ".dashboard-local",
    ".release-backups",
}

EXACT_FILES = [
    "README.md",
    "COPYRIGHT",
    "THIRD_PARTY_NOTICES.md",
    ".gitignore",
    ".env.example",
    "compose.yaml",
    "Dockerfile.n8n",
    "Dockerfile.espocrm",
    "release/phase-7c-release-manifest.json",
    "release/proposed-public/STRUCTURE.md",
    "release/sanitized-exports/MANIFEST.json",
    "release/sanitized-exports/docs/phase-5-completion.public.md",
    "workflows/README.md",
]

DOC_FILES = [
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
    "docs/phase-7b-4-manual-time-study.md",
    "docs/phase-7b-5-limitations-and-future-work.md",
    "docs/phase-7b-5-evidence-index.md",
    "docs/phase-7b-5-executive-summary.md",
    "docs/product/overview.md",
    "docs/product/publication-security.md",
    "docs/product/screenshot-specification.md",
    "docs/product/interface-presentation-review.md",
    "docs/product/walkthrough.md",
    "docs/product/media/README.md",
    "docs/product/media/nexus-ops-banner.svg",
    "docs/product/media/system-architecture.svg",
    "docs/product/media/business-automation-workflow.svg",
    "docs/product/media/human-approval-trust-boundary.svg",
    "docs/engineering/README.md",
    "docs/assets/screenshots/operations-overview.png",
    "docs/assets/screenshots/email-intelligence.png",
    "docs/assets/screenshots/finance-operations.png",
    "docs/assets/screenshots/sales-operations.png",
    "docs/assets/screenshots/customer-support.png",
    "docs/assets/screenshots/approval-workspace.png",
    "docs/assets/screenshots/operational-monitoring.png",
]

SCRIPT_FILES = [
    "scripts/init-secrets.ps1",
    "scripts/init-secrets.sh",
    "scripts/init-espocrm-secrets.ps1",
    "scripts/init-espocrm-secrets.sh",
    "scripts/init-ollama.ps1",
    "scripts/init-ollama.sh",
    "scripts/verify-ollama.ps1",
    "scripts/init-dashboard.ps1",
    "scripts/init-dashboard-actions.ps1",
    "scripts/apply-nexus-ops-migrations.ps1",
    "scripts/apply-nexus-ops-migrations.sh",
    "scripts/verify-workflow-parity.py",
    "scripts/release-backup.py",
    "scripts/docker_resource_guard.py",
    "scripts/protect-secret-path.ps1",
    "scripts/audit-git-secrets.py",
    "scripts/audit-phase-8a-publication.py",
    "scripts/prepare-sanitized-exports.py",
    "scripts/verify-presentation.py",
    "scripts/verify-phase-7c-docs.py",
    "scripts/package-public-release.py",
    "scripts/verify-public-release.py",
    "scripts/capture-product-screenshots.cjs",
]

EVAL_EXACT = [
    "eval/metrics.py",
    "eval/smoke.py",
    "eval/configs/suites.json",
    "eval/datasets/catalog.json",
    "eval/datasets/commercial-assumptions.example.json",
    "eval/commercial/__init__.py",
    "eval/commercial/calculator.py",
    "eval/commercial/run_calculator.py",
    "eval/commercial/evidence/measured-evidence-7b3f.json",
    "eval/commercial/scenarios/unmeasured.template.json",
    "eval/commercial/scenarios/conservative.illustrative.json",
    "eval/commercial/scenarios/moderate.illustrative.json",
    "eval/commercial/scenarios/optimistic.illustrative.json",
    "eval/commercial/templates/manual-time-study-template.csv",
    "eval/results/phase-7b-5-final-scorecard.json",
    "eval/results/phase-7b-5-evidence-index.json",
    "eval/results/phase-7b-4-commercial-results.json",
    "eval/results/phase-7b-3f-final-results.json",
    "eval/results/phase-7b-3f-scorecard.json",
    "eval/results/phase-7b-3f-verification.json",
    "eval/results/phase-7b-3f-resources.json",
    "eval/results/phase-7b-3f-email-boundaries-summary.json",
    "eval/results/phase-7b-3f-invoice-baseline-summary.json",
    "eval/results/phase-7b-3f-sales-support-baseline-summary.json",
    "eval/results/phase-7b-3f-support-draft-safety.json",
    "eval/results/phase-7b-2b-invoice-summary.json",
    "eval/results/phase-7b-3a-security-summary.json",
    "eval/results/phase-7b-3e-lease.json",
]

# Overlay map: release-relative sanitized source -> destination under workflows/
SANITIZED_OVERLAYS = {
    "release/sanitized-exports/workflows/nexus-ops-email-intake-phase-5c-2.export.json":
        "workflows/nexus-ops-email-intake-phase-5c-2.export.json",
    "release/sanitized-exports/workflows/nexus-ops-business-router-phase-5c-2.export.json":
        "workflows/nexus-ops-business-router-phase-5c-2.export.json",
    "release/sanitized-exports/workflows/nexus-ops-support-ticket-processing-phase-5c-2.export.json":
        "workflows/nexus-ops-support-ticket-processing-phase-5c-2.export.json",
    "release/sanitized-exports/workflows/backups/phase-5c-2/email-intake.published.export.json":
        "workflows/backups/phase-5c-2/email-intake.published.export.json",
    "release/sanitized-exports/workflows/backups/phase-5c-2/business-router.published.export.json":
        "workflows/backups/phase-5c-2/business-router.published.export.json",
}

EMAIL_RE = re.compile(rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
SECRET_RE = re.compile(
    rb"-----BEGIN (?:RSA |DSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----|"
    rb"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{40,})\b|"
    rb"(?<!\d)\d{7,13}:[A-Za-z0-9_-]{35}(?![A-Za-z0-9_-])|"
    rb"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b|"
    rb"N8N_ENCRYPTION_KEY\s*=\s*(?!CHANGE_ME_)[A-Za-z0-9+/=]{16,}"
)
HOME_RE = re.compile(rb"(?:C:\\Users\\|/Users/)[A-Za-z0-9._-]+")
DISALLOWED_TERM = re.compile(
    rb"(?i)\b(upwork|fiverr|recruiter|freelance|portfolio project|job application)\b"
)
ALLOW_EMAIL_DOMAINS = {
    b"example.com",
    b"n8n.io",
    b"localhost",
    b"docker.com",
    b"github.com",
    b"test.local",
    b"nexus-demo.lab",
}


def should_skip(path: Path) -> bool:
    return any(part in SKIP_DIR_NAMES for part in path.parts)


def copy_one(src: Path, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dest)


def inventory_file(dest_root: Path, rel: str, inventory: dict[str, dict]) -> None:
    path = dest_root / rel
    data = path.read_bytes()
    inventory[rel.replace("\\", "/")] = {
        "path": rel.replace("\\", "/"),
        "sha256": hashlib.sha256(data).hexdigest(),
        "bytes": len(data),
    }


def copy_allowlisted_file(rel: str, dest_root: Path, inventory: dict[str, dict]) -> None:
    src = ROOT / rel
    if not src.is_file():
        raise FileNotFoundError(f"missing required allowlist file: {rel}")
    copy_one(src, dest_root / rel)
    inventory_file(dest_root, rel, inventory)


def copy_tree(src_dir: Path, dest_dir: Path, dest_root: Path, inventory: dict[str, dict],
              suffix_allow: set[str] | None = None, name_allow: set[str] | None = None) -> None:
    name_allow = name_allow or set()
    for path in sorted(src_dir.rglob("*")):
        if not path.is_file() or should_skip(path.relative_to(src_dir)):
            continue
        if suffix_allow is not None:
            if path.suffix.lower() not in suffix_allow and path.name not in name_allow:
                continue
        rel = (dest_dir.relative_to(dest_root) / path.relative_to(src_dir)).as_posix()
        copy_one(path, dest_root / rel)
        inventory_file(dest_root, rel, inventory)


def copy_workflows(dest_root: Path, inventory: dict[str, dict]) -> None:
    """Copy top-level workflow exports + README; overlay sanitized personal-mailbox files."""
    wf = ROOT / "workflows"
    for path in sorted(wf.glob("*.json")):
        rel = f"workflows/{path.name}"
        copy_one(path, dest_root / rel)
        inventory_file(dest_root, rel, inventory)
    if (wf / "README.md").is_file():
        copy_one(wf / "README.md", dest_root / "workflows/README.md")
        inventory_file(dest_root, "workflows/README.md", inventory)

    for src_rel, dest_rel in SANITIZED_OVERLAYS.items():
        src = ROOT / src_rel
        if not src.is_file():
            raise FileNotFoundError(src_rel)
        copy_one(src, dest_root / dest_rel)
        inventory_file(dest_root, dest_rel, inventory)


def copy_eval_datasets(dest_root: Path, inventory: dict[str, dict]) -> None:
    datasets = ROOT / "eval" / "datasets"
    if not datasets.exists():
        return
    for path in sorted(datasets.rglob("*")):
        if not path.is_file() or should_skip(path.relative_to(datasets)):
            continue
        # Keep methodology artifacts; skip accidental local env copies
        if path.name.endswith(".local.env"):
            continue
        rel = f"eval/datasets/{path.relative_to(datasets).as_posix()}"
        copy_one(path, dest_root / rel)
        inventory_file(dest_root, rel, inventory)


def write_release_notes(dest_root: Path, inventory: dict[str, dict]) -> None:
    text = """# NEXUS OPS clean release package

Standalone sanitized product snapshot for the public GitHub repository.

- Private Git history is not included.
- Workflow exports that previously contained personal mailbox metadata are replaced with sanitized placeholders (`operator@example.com`).
- Original NEXUS OPS code remains under copyright; see `COPYRIGHT`. No open-source license grant is implied.
- Third-party components remain under their upstream terms; see `THIRD_PARTY_NOTICES.md`.
- Clean-machine deployment was not re-tested by the packaging process.
"""
    path = dest_root / "RELEASE_NOTES.md"
    path.write_text(text, encoding="utf-8")
    inventory_file(dest_root, "RELEASE_NOTES.md", inventory)


def rewrite_engineering_readme(dest_root: Path, inventory: dict[str, dict]) -> None:
    text = """# Engineering reference

Selected evaluation and limitations documents ship with this release under `docs/`.

Historical private milestone reports and incident working notes are not part of the clean public package. Day-to-day product documentation starts at [Documentation index](../README.md).

Recommended reading:

1. [Technical evaluation](../phase-7b-final-evaluation.md)
2. [Backup and recovery](../backup-and-recovery.md)
3. [Limitations and future work](../phase-7b-5-limitations-and-future-work.md)
4. [Evidence index](../phase-7b-5-evidence-index.md)
"""
    path = dest_root / "docs/engineering/README.md"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")
    inventory_file(dest_root, "docs/engineering/README.md", inventory)


def sanitize_scan(dest_root: Path) -> dict:
    findings = {
        "personal_or_non_example_emails": [],
        "secret_markers": [],
        "home_paths": [],
        "disallowed_terminology": [],
        "gmail_domains": [],
        "screenshot_embedded_emails": [],
        "screenshots_reviewed": [],
    }
    for path in dest_root.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(dest_root).as_posix()
        try:
            data = path.read_bytes()
        except OSError:
            continue
        if path.suffix.lower() in {".png", ".jpg", ".jpeg", ".gif", ".webp"}:
            if "screenshots" in path.parts:
                findings["screenshots_reviewed"].append({"path": rel, "bytes": len(data)})
                for match in EMAIL_RE.finditer(data):
                    domain = match.group(0).rsplit(b"@", 1)[-1].lower()
                    findings["screenshot_embedded_emails"].append(
                        {"path": rel, "sanitized": f"<redacted>@{domain.decode('utf-8', 'ignore')}"}
                    )
            continue
        if path.suffix.lower() in {".pdf", ".woff", ".woff2"}:
            continue
        if len(data) > 8_000_000:
            continue
        for match in EMAIL_RE.finditer(data):
            email = match.group(0)
            domain = email.rsplit(b"@", 1)[-1].lower()
            if domain in ALLOW_EMAIL_DOMAINS or domain.endswith(
                (b".example", b".test", b".invalid", b".local", b".lab")
            ):
                continue
            findings["personal_or_non_example_emails"].append(
                {"path": rel, "sanitized": f"<redacted>@{domain.decode('utf-8', 'ignore')}"}
            )
            if domain == b"gmail.com":
                findings["gmail_domains"].append({"path": rel})
        if SECRET_RE.search(data):
            findings["secret_markers"].append({"path": rel})
        if HOME_RE.search(data):
            findings["home_paths"].append({"path": rel})
        # Product-facing surfaces only; audit scripts intentionally mention banned terms.
        if DISALLOWED_TERM.search(data) and (
            rel.startswith("docs/")
            or rel.startswith("dashboard/")
            or rel in {"README.md", "RELEASE_NOTES.md"}
        ):
            findings["disallowed_terminology"].append({"path": rel})
    return findings


def write_manifests(dest_root: Path, inventory: dict[str, dict], findings: dict) -> dict:
    generated = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    audit = {
        "kind": "public_release_security_audit",
        "generated_utc": generated,
        "release_root": str(dest_root),
        "publication_blocked_until_explicit_approval": False,
        "copyright_notice_present": True,
        "open_source_license_grant": False,
        "clean_machine_install_tested": False,
        "findings": findings,
        "summary": {
            "files": len(inventory),
            "non_example_email_files": len({x["path"] for x in findings["personal_or_non_example_emails"]}),
            "gmail_files": len({x["path"] for x in findings["gmail_domains"]}),
            "secret_marker_files": len(findings["secret_markers"]),
            "home_path_files": len(findings["home_paths"]),
            "disallowed_terminology_files": len(findings["disallowed_terminology"]),
            "screenshots_reviewed": len(findings["screenshots_reviewed"]),
            "screenshot_embedded_email_hits": len(findings["screenshot_embedded_emails"]),
        },
    }
    release_dir = dest_root / "release"
    release_dir.mkdir(parents=True, exist_ok=True)
    (release_dir / "publication-security-audit.json").write_text(json.dumps(audit, indent=2) + "\n", encoding="utf-8")
    inventory_file(dest_root, "release/publication-security-audit.json", inventory)

    rows = sorted(inventory.values(), key=lambda row: row["path"])
    # SHA256SUMS excludes itself
    sums_lines = [f"{row['sha256']}  {row['path']}" for row in rows]
    sums_body = "\n".join(sums_lines) + "\n"
    (release_dir / "SHA256SUMS").write_text(sums_body, encoding="utf-8")
    inventory_file(dest_root, "release/SHA256SUMS", inventory)

    rows = sorted(inventory.values(), key=lambda row: row["path"])
    (release_dir / "FILE_INVENTORY.json").write_text(
        json.dumps({"generated_utc": generated, "count": len(rows), "files": rows}, indent=2) + "\n",
        encoding="utf-8",
    )
    inventory_file(dest_root, "release/FILE_INVENTORY.json", inventory)

    # Refresh inventory after adding inventory file itself
    rows = sorted(inventory.values(), key=lambda row: row["path"])
    (release_dir / "FILE_INVENTORY.json").write_text(
        json.dumps({"generated_utc": generated, "count": len(rows), "files": rows}, indent=2) + "\n",
        encoding="utf-8",
    )
    inventory_file(dest_root, "release/FILE_INVENTORY.json", inventory)

    blocked = bool(
        audit["summary"]["gmail_files"]
        or audit["summary"]["secret_marker_files"]
        or audit["summary"]["home_path_files"]
        or audit["summary"]["screenshot_embedded_email_hits"]
    )
    report = {
        "ok": not blocked and audit["summary"]["disallowed_terminology_files"] == 0,
        "release_root": str(dest_root),
        "file_count": len(inventory),
        "security_summary": audit["summary"],
        "publication_ready": False,
        "blockers": [
            "Clean-machine installation was not tested by packaging",
        ],
    }
    if blocked:
        report["blockers"].insert(0, "Unresolved sensitive content markers remain in the release tree")
    if audit["summary"]["disallowed_terminology_files"]:
        report["blockers"].insert(0, "Disallowed freelance/portfolio terminology remains in product files")
    (release_dir / "VERIFICATION-REPORT.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    inventory_file(dest_root, "release/VERIFICATION-REPORT.json", inventory)

    # Final inventory rewrite including verification report
    rows = sorted(inventory.values(), key=lambda row: row["path"])
    (release_dir / "FILE_INVENTORY.json").write_text(
        json.dumps({"generated_utc": generated, "count": len(rows), "files": rows}, indent=2) + "\n",
        encoding="utf-8",
    )
    return report


def main(argv: list[str] | None = None) -> int:
    argv = argv if argv is not None else sys.argv
    out = Path(argv[1]).resolve() if len(argv) > 1 else DEFAULT_OUT.resolve()
    root = ROOT.resolve()
    if out == root or root in out.parents:
        print("Refusing to write the release tree inside the private repository", file=sys.stderr)
        return 2

    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)

    inventory: dict[str, dict] = {}

    try:
        for rel in EXACT_FILES + DOC_FILES + SCRIPT_FILES + EVAL_EXACT:
            # engineering README rewritten later for release self-containment
            if rel == "docs/engineering/README.md":
                continue
            copy_allowlisted_file(rel, out, inventory)

        copy_tree(
            ROOT / "dashboard",
            out / "dashboard",
            out,
            inventory,
            suffix_allow={".ts", ".tsx", ".js", ".jsx", ".css", ".html", ".json", ".svg", ".md", ".py", ".txt"},
            name_allow={"Dockerfile", "index.html", "requirements.txt", "server.py", "monitoring.py"},
        )
        for dirname in ("database", "custom-nodes", "tests", "benchmarks", "sample-data"):
            src = ROOT / dirname
            if src.exists():
                copy_tree(src, out / dirname, out, inventory)

        copy_workflows(out, inventory)
        copy_eval_datasets(out, inventory)
        write_release_notes(out, inventory)
        rewrite_engineering_readme(out, inventory)

        findings = sanitize_scan(out)
        report = write_manifests(out, inventory, findings)
    except FileNotFoundError as exc:
        print(str(exc), file=sys.stderr)
        return 2

    pointer = ROOT / "release/public-release-pointer.json"
    pointer.write_text(
        json.dumps(
            {
                "release_root": str(out),
                "generated_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                "file_count": report["file_count"],
                "security_summary": report["security_summary"],
                "ok": report["ok"],
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    print(json.dumps(report, indent=2))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
