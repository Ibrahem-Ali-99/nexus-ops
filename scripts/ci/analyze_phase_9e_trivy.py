#!/usr/bin/env python3
"""Classify Phase 9D Trivy HIGH findings for the dashboard image (no silent suppression)."""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "eval" / "results" / "phase-9e-trivy-analysis.json"

# CVE family notes for loopback, non-root (UID 65534), no host mount helpers in the dashboard process.
CVE_NOTES: dict[str, dict] = {
    "CVE-2026-76642": {
        "family": "util-linux mount helper",
        "applicable": False,
        "exploitability": "low_in_deployed_config",
        "rationale": "Requires mount helper / privileged mount path; dashboard runs non-root without host mount operations.",
        "remediation": "Rebuild dashboard base image when Debian util-linux security updates are available.",
        "residual_risk": "Supply-chain residual until base image refreshes.",
    },
    "CVE-2026-78408": {
        "family": "util-linux nsenter cgroup",
        "applicable": False,
        "exploitability": "low_in_deployed_config",
        "rationale": "nsenter/--join-cgroup not invoked by dashboard FastAPI process.",
        "remediation": "Track util-linux package updates in python:3.12-slim base.",
        "residual_risk": "Same as sibling util-linux CVEs.",
    },
    "CVE-2026-78409": {
        "family": "util-linux X-mount.subdir",
        "applicable": False,
        "exploitability": "low_in_deployed_config",
        "rationale": "Detached-tree mount resolution unused by dashboard container entrypoint.",
        "remediation": "Base image package update.",
        "residual_risk": "Residual OS package risk.",
    },
    "CVE-2026-78410": {
        "family": "util-linux restricted bind mounts",
        "applicable": False,
        "exploitability": "low_in_deployed_config",
        "rationale": "Bind-mount pinning issue affects mount tooling, not uvicorn app path.",
        "remediation": "Base image package update.",
        "residual_risk": "Residual OS package risk.",
    },
    "CVE-2026-54369": {
        "family": "libacl symlink traversal",
        "applicable": "conditional",
        "exploitability": "low_to_medium",
        "rationale": "Privilege escalation via libacl typically needs local attacker + crafted paths; container is read-only rootfs with dropped caps in greenfield profile.",
        "remediation": "Upgrade libacl when Debian fix lands; keep read_only + cap_drop on dashboard.",
        "residual_risk": "Shared library present; keep filesystem controls.",
    },
    "CVE-2025-69720": {
        "family": "ncurses",
        "applicable": False,
        "exploitability": "low_in_deployed_config",
        "rationale": "ncurses used by CLI utilities; dashboard does not expose interactive terminal apps to untrusted input.",
        "remediation": "Base image refresh.",
        "residual_risk": "Library present in image layers.",
    },
    "CVE-2026-119373": {
        "family": "sqlite3",
        "applicable": "conditional",
        "exploitability": "low",
        "rationale": "Dashboard uses PostgreSQL via psycopg; sqlite may be transitive/system. No operator-facing sqlite API.",
        "remediation": "Upgrade libsqlite3 with base image; confirm no runtime sqlite usage.",
        "residual_risk": "If a dependency opens sqlite, reassess.",
    },
    "CVE-2026-119374": {
        "family": "sqlite3",
        "applicable": "conditional",
        "exploitability": "low",
        "rationale": "Same as CVE-2026-119373.",
        "remediation": "Base image refresh.",
        "residual_risk": "Transitive OS package residual.",
    },
    "CVE-2026-119379": {
        "family": "sqlite3",
        "applicable": "conditional",
        "exploitability": "low",
        "rationale": "Same as CVE-2026-119373.",
        "remediation": "Base image refresh.",
        "residual_risk": "Transitive OS package residual.",
    },
    "CVE-2026-107494": {
        "family": "openssl",
        "applicable": False,
        "exploitability": "remediated",
        "rationale": "QUIC DoS; OpenSSL upgraded to 3.5.10-1~deb13u1 (DSA-6682-1) in Phase 9E.1. Absent from post-remediation Trivy scan.",
        "remediation": "Completed: pin openssl/libssl3t64/openssl-provider-legacy=3.5.10-1~deb13u1 in dashboard Dockerfile.",
        "residual_risk": "None for this CVE while package remains >= 3.5.10.",
    },
    "CVE-2026-124709": {
        "family": "openssl",
        "applicable": False,
        "exploitability": "remediated",
        "rationale": "QUIC server memory retention; remediated with OpenSSL 3.5.10-1~deb13u1 in Phase 9E.1.",
        "remediation": "Completed with DSA-6682-1 package upgrade.",
        "residual_risk": "None for this CVE while package remains >= 3.5.10.",
    },
    "CVE-2026-16742": {
        "family": "systemd/udev libs",
        "applicable": False,
        "exploitability": "low_in_deployed_config",
        "rationale": "libsystemd/libudev present as shared libs; dashboard does not manage host devices or systemd units.",
        "remediation": "Base image refresh.",
        "residual_risk": "OS library residual.",
    },
    "CVE-2026-9538": {
        "family": "perl-base",
        "applicable": False,
        "exploitability": "low_in_deployed_config",
        "rationale": "perl-base is OS layer; dashboard entrypoint is Python uvicorn only.",
        "remediation": "Base image refresh.",
        "residual_risk": "Unused interpreter residual.",
    },
}


def load_trivy() -> dict:
    candidates = [
        # Prefer post-remediation 9E.1 scan when present.
        ROOT / "eval" / "results" / "phase-9e1-trivy-dashboard.json",
        ROOT / "eval" / "results" / "phase-9d-trivy-dashboard.json",
        Path(r"D:\nexus-ops-ci-artifacts\9e-trivy\phase-9d-trivy-dashboard.json"),
    ]
    for path in candidates:
        if path.is_file():
            return json.loads(path.read_text(encoding="utf-8")), str(path)
    raise FileNotFoundError("phase-9e1/phase-9d trivy dashboard JSON not found under eval/results/")


def main() -> int:
    raw, source = load_trivy()
    findings = []
    by_cve: dict[str, list] = defaultdict(list)
    for result in raw.get("Results") or []:
        target = result.get("Target")
        for vuln in result.get("Vulnerabilities") or []:
            cve = vuln.get("VulnerabilityID") or "UNKNOWN"
            item = {
                "cve": cve,
                "severity": vuln.get("Severity"),
                "package": vuln.get("PkgName"),
                "installed": vuln.get("InstalledVersion"),
                "fixed": vuln.get("FixedVersion"),
                "title": vuln.get("Title"),
                "target": target,
            }
            findings.append(item)
            by_cve[cve].append(item)

    unique = []
    applicable_true = []
    applicable_conditional = []
    not_applicable = []
    undocumented = []
    for cve, items in sorted(by_cve.items()):
        note = CVE_NOTES.get(cve)
        packages = sorted({i["package"] for i in items})
        entry = {
            "cve": cve,
            "severity": items[0]["severity"],
            "packages": packages,
            "occurrence_count": len(items),
            "analysis": note
            or {
                "family": "undocumented",
                "applicable": "unknown",
                "exploitability": "unknown",
                "rationale": "No Phase 9E classification written; treat as open residual risk.",
                "remediation": "Investigate before customer exposure.",
                "residual_risk": "Unclassified HIGH finding.",
            },
        }
        unique.append(entry)
        app = entry["analysis"].get("applicable")
        if app is True:
            applicable_true.append(cve)
        elif app == "conditional":
            applicable_conditional.append(cve)
        elif app is False:
            not_applicable.append(cve)
        else:
            undocumented.append(cve)

    payload = {
        "phase": "9E",
        "kind": "trivy_dashboard_analysis",
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "source": source,
        "total_finding_rows": len(findings),
        "unique_cves": len(unique),
        "severity_counts": {
            "CRITICAL": sum(1 for f in findings if f["severity"] == "CRITICAL"),
            "HIGH": sum(1 for f in findings if f["severity"] == "HIGH"),
        },
        "classification_summary": {
            "applicable_true": applicable_true,
            "applicable_conditional": applicable_conditional,
            "not_applicable_in_deployed_config": not_applicable,
            "undocumented": undocumented,
        },
        "policy": {
            "suppress_for_green_report": False,
            "customer_exposure_blockers": applicable_true,
            "note": "OpenSSL CVE-2026-107494/124709 cleared in 9E.1 via 3.5.10 packages. Residual HIGHs remain classified; rate-limit/showcase controls still required for customer exposure.",
        },
        "unique_cve_analyses": unique,
        "npm_audit_phase_9d": {"high": 0, "critical": 0, "total": 0, "source": "phase-9d-npm-audit"},
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"ok": True, "unique_cves": len(unique), "applicable_true": applicable_true}, indent=2))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:  # noqa: BLE001
        print(json.dumps({"ok": False, "error": str(exc)}), file=sys.stderr)
        raise SystemExit(1)
