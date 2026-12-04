#!/usr/bin/env python3
"""Compare Phase 9E vs 9E.1 Trivy HIGH findings after OpenSSL remediation."""
from __future__ import annotations

import json
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "eval" / "results" / "phase-9e1-trivy-analysis.json"
BEFORE = ROOT / "eval" / "results" / "phase-9d-trivy-dashboard.json"
AFTER = ROOT / "eval" / "results" / "phase-9e1-trivy-dashboard.json"

# Reuse 9E classifications; OpenSSL blockers should be absent after remediation.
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


def collect(path: Path) -> tuple[list[dict], dict[str, list]]:
    raw = json.loads(path.read_text(encoding="utf-8"))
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
    return findings, by_cve


def classify(by_cve: dict[str, list]) -> dict:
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
                "rationale": "No Phase 9E.1 classification written; treat as open residual risk.",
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
    return {
        "unique_cve_analyses": unique,
        "classification_summary": {
            "applicable_true": applicable_true,
            "applicable_conditional": applicable_conditional,
            "not_applicable_in_deployed_config": not_applicable,
            "undocumented": undocumented,
        },
        "total_finding_rows": sum(len(v) for v in by_cve.values()),
        "unique_cves": len(unique),
    }


def main() -> int:
    before_rows, before_cves = collect(BEFORE)
    after_rows, after_cves = collect(AFTER)
    after = classify(after_cves)
    cleared = sorted(set(before_cves) - set(after_cves))
    introduced = sorted(set(after_cves) - set(before_cves))
    payload = {
        "phase": "9E.1",
        "kind": "trivy_dashboard_remediation_analysis",
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "before": {
            "source": str(BEFORE.relative_to(ROOT)),
            "total_finding_rows": len(before_rows),
            "unique_cves": len(before_cves),
            "severity_counts": {
                "CRITICAL": sum(1 for f in before_rows if f["severity"] == "CRITICAL"),
                "HIGH": sum(1 for f in before_rows if f["severity"] == "HIGH"),
            },
            "customer_exposure_blockers": ["CVE-2026-107494", "CVE-2026-124709"],
        },
        "after": {
            "source": str(AFTER.relative_to(ROOT)),
            "total_finding_rows": after["total_finding_rows"],
            "unique_cves": after["unique_cves"],
            "severity_counts": {
                "CRITICAL": sum(1 for rows in after_cves.values() for f in rows if f["severity"] == "CRITICAL"),
                "HIGH": sum(1 for rows in after_cves.values() for f in rows if f["severity"] == "HIGH"),
            },
            "classification_summary": after["classification_summary"],
            "unique_cve_analyses": after["unique_cve_analyses"],
            "customer_exposure_blockers": after["classification_summary"]["applicable_true"],
        },
        "delta": {
            "high_rows_before": len(before_rows),
            "high_rows_after": len(after_rows),
            "high_rows_delta": len(after_rows) - len(before_rows),
            "unique_cves_before": len(before_cves),
            "unique_cves_after": len(after_cves),
            "cleared_cves": cleared,
            "introduced_cves": introduced,
            "openssl_blockers_cleared": all(
                c in cleared for c in ("CVE-2026-107494", "CVE-2026-124709")
            ),
        },
        "policy": {
            "suppress_for_green_report": False,
            "note": "OpenSSL packages upgraded to 3.5.10-1~deb13u1; residual HIGHs remain classified, not suppressed.",
        },
        "four_hour_soak": {
            "status": "incomplete",
            "deferred": True,
            "resources_required": [
                "Host free RAM >= 4.0 GiB while greenfield + operational stacks remain up",
                "No Restarting/unhealthy core containers on nexus-ops / atlas / titan / forge during soak",
                "Authorize py -3 scripts/run_phase_9e_reliability.py --hours 4 after gates clear",
            ],
        },
    }
    OUT.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(
        json.dumps(
            {
                "ok": True,
                "openssl_blockers_cleared": payload["delta"]["openssl_blockers_cleared"],
                "high_before": len(before_rows),
                "high_after": len(after_rows),
                "cleared": cleared,
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
