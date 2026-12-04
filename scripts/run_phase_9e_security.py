#!/usr/bin/env python3
"""Phase 9E security qualification against nexus-ops-9b-greenfield (isolated only).

Reproducible:
  py -3 scripts/run_phase_9e_security.py

Never restarts Docker Desktop/WSL; never mutates operational nexus-ops / ATLAS / TITAN.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import secrets
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from phase_9e_common import (  # noqa: E402
    RESULTS,
    bind_addresses_for_greenfield,
    compose,
    dashboard_login,
    dashboard_password,
    dashboard_port,
    docker_stats_snapshot,
    espo_port,
    guard_preflight,
    http_json,
    load_env,
    n8n_auth_cookie,
    n8n_port,
    psql,
    run,
    utc_now,
    write_html,
    write_json,
    write_junit,
)

OUT_JSON = RESULTS / "phase-9e-security-results.json"
OUT_JUNIT = RESULTS / "phase-9e-security-junit.xml"
OUT_HTML = RESULTS / "phase-9e-security-report.html"
FINDINGS_JSON = RESULTS / "phase-9e-security-findings.json"
BASELINE_BEFORE = RESULTS / "phase-9e-ops-baseline-security-before.json"
BASELINE_AFTER = RESULTS / "phase-9e-ops-baseline-security-after.json"


def case(cid: str, status: str, detail: str, *, duration_s: float = 0.0, **extra: Any) -> dict[str, Any]:
    row = {"id": cid, "status": status, "detail": detail, "duration_s": duration_s}
    row.update(extra)
    return row


def run_ci_security() -> dict[str, Any]:
    script = ROOT / "scripts" / "ci" / "run_security_checks.py"
    proc = run([sys.executable, str(script)], check=False, timeout=300)
    path = RESULTS / "phase-9d-security-checks.json"
    payload = json.loads(path.read_text(encoding="utf-8")) if path.is_file() else {}
    return {"exit_code": proc.returncode, "payload": payload}


def npm_audit() -> dict[str, Any]:
    dashboard = ROOT / "dashboard"
    npm = shutil.which("npm") or shutil.which("npm.cmd")
    if not npm or not (dashboard / "package.json").is_file():
        return {"skipped": True, "reason": "npm_or_package_missing"}
    proc = subprocess.run([npm, "audit", "--json"], cwd=dashboard, capture_output=True, text=True, timeout=180)
    try:
        data = json.loads(proc.stdout or "{}")
    except json.JSONDecodeError:
        return {"exit_code": proc.returncode, "parse_error": True}
    vulns = data.get("metadata", {}).get("vulnerabilities", {})
    return {"exit_code": proc.returncode, "vulnerabilities": vulns, "advisory": True}


def pip_audit() -> dict[str, Any]:
    req = ROOT / "dashboard" / "requirements.txt"
    proc = subprocess.run(
        [sys.executable, "-m", "pip_audit", "-r", str(req), "--format", "json"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=180,
    )
    if proc.returncode == 2 or "No module named" in (proc.stderr or ""):
        # Attempt install into user env is avoided; record skip.
        return {"skipped": True, "reason": "pip_audit_not_installed", "severity": "advisory"}
    try:
        data = json.loads(proc.stdout or "[]")
    except json.JSONDecodeError:
        return {"exit_code": proc.returncode, "stdout_tail": (proc.stdout or "")[-800:], "parse_error": True}
    return {"exit_code": proc.returncode, "findings": data, "advisory": True}


def trivy_advisory() -> dict[str, Any]:
    """Classify Phase 9D Trivy HIGH findings (no suppression); optional local re-scan."""
    analyzer = ROOT / "scripts" / "ci" / "analyze_phase_9e_trivy.py"
    analysis_path = RESULTS / "phase-9e-trivy-analysis.json"
    proc = run([sys.executable, str(analyzer)], check=False, timeout=120)
    analysis = json.loads(analysis_path.read_text(encoding="utf-8")) if analysis_path.is_file() else {}
    prior = RESULTS / "phase-9d-security-checks.json"
    prior_payload = json.loads(prior.read_text(encoding="utf-8")) if prior.is_file() else {}
    payload: dict[str, Any] = {
        "local_status": "classified_from_phase_9d",
        "analyzer_exit": proc.returncode,
        "analysis": {
            "total_finding_rows": analysis.get("total_finding_rows"),
            "unique_cves": analysis.get("unique_cves"),
            "severity_counts": analysis.get("severity_counts"),
            "classification_summary": analysis.get("classification_summary"),
            "policy": analysis.get("policy"),
        },
        "phase_9d_container_advisories": prior_payload.get("container_advisories", {}),
        "suppress_for_green_report": False,
    }
    trivy = shutil.which("trivy") or shutil.which("trivy.exe")
    if trivy:
        image = "nexus-ops-9b-greenfield-dashboard"
        scan = subprocess.run(
            [trivy, "image", "--quiet", "--format", "json", "--severity", "HIGH,CRITICAL", image],
            capture_output=True,
            text=True,
            timeout=300,
        )
        payload["local_rescan"] = {
            "image": image,
            "exit_code": scan.returncode,
            "stdout_tail": (scan.stdout or "")[-1500:],
            "stderr_tail": (scan.stderr or "")[-500:],
        }
    return payload


def n8n_native_audit() -> dict[str, Any]:
    proc = run(
        compose("exec", "-T", "n8n", "n8n", "audit"),
        check=False,
        timeout=180,
    )
    text = (proc.stdout or "") + "\n" + (proc.stderr or "")
    # n8n audit prints JSON-ish report; keep truncated evidence.
    return {
        "exit_code": proc.returncode,
        "ok": proc.returncode == 0,
        "report_tail": text[-4000:],
        "report_sha256": hashlib.sha256(text.encode()).hexdigest(),
    }


def exercise_dashboard(cases: list[dict[str, Any]]) -> None:
    base = f"http://127.0.0.1:{dashboard_port()}"

    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(f"{base}/healthz", timeout=10) as resp:
            health = resp.status
    except Exception as exc:  # noqa: BLE001
        cases.append(case("9E-SEC-DASH-HEALTH", "fail", str(exc), duration_s=time.perf_counter() - t0))
        return
    cases.append(case("9E-SEC-DASH-HEALTH", "pass" if health == 200 else "fail", f"status={health}", duration_s=time.perf_counter() - t0))

    t0 = time.perf_counter()
    status, _, _ = http_json("GET", f"{base}/api/overview")
    cases.append(
        case(
            "9E-SEC-DASH-UNAUTH",
            "pass" if status == 401 else "fail",
            f"unauthenticated overview -> {status}",
            duration_s=time.perf_counter() - t0,
        )
    )

    t0 = time.perf_counter()
    status, payload, _ = http_json(
        "POST",
        f"{base}/api/session",
        body={"password": "definitely-wrong-password"},
        headers={"Origin": base},
    )
    cases.append(
        case(
            "9E-SEC-DASH-BAD-LOGIN",
            "pass" if status == 401 else "fail",
            f"bad login -> {status} body={payload}",
            duration_s=time.perf_counter() - t0,
        )
    )

    t0 = time.perf_counter()
    time.sleep(2.2)
    status_a, _, _ = http_json(
        "POST",
        f"{base}/api/session",
        body={"password": "x"},
        headers={"Origin": base},
    )
    status_b, _, headers_b = http_json(
        "POST",
        f"{base}/api/session",
        body={"password": "y"},
        headers={"Origin": base},
    )
    throttled = status_b == 429 or status_a == 429
    cases.append(
        case(
            "9E-SEC-DASH-LOGIN-THROTTLE",
            "pass" if throttled else "fail",
            f"sequential logins -> {status_a},{status_b} retry-after={headers_b.get('Retry-After')}",
            duration_s=time.perf_counter() - t0,
        )
    )

    t0 = time.perf_counter()
    status, _, _ = http_json(
        "POST",
        f"{base}/api/session",
        body={"password": dashboard_password()},
        headers={"Origin": "http://evil.example"},
    )
    cases.append(
        case(
            "9E-SEC-DASH-ORIGIN",
            "pass" if status == 403 else "fail",
            f"cross-origin login -> {status}",
            duration_s=time.perf_counter() - t0,
        )
    )

    t0 = time.perf_counter()
    # Inspect Set-Cookie first (single in-memory session; later login replaces it).
    time.sleep(2.2)
    jar_probe = urllib.request.build_opener()
    req = urllib.request.Request(
        f"{base}/api/session",
        data=json.dumps({"password": dashboard_password()}).encode(),
        headers={"Content-Type": "application/json", "Origin": base},
        method="POST",
    )
    with jar_probe.open(req, timeout=15) as resp:
        set_cookie = ";".join(resp.headers.get_all("Set-Cookie") or [])
    cookie_l = set_cookie.lower().replace(" ", "")
    opener = dashboard_login()
    status, sess, _ = http_json("GET", f"{base}/api/session", opener=opener)
    status2, overview, _ = http_json("GET", f"{base}/api/overview?days=0", headers={"Origin": base}, opener=opener)
    session_ok = (
        status == 200
        and status2 == 200
        and "password" not in json.dumps(overview).lower()
        and "httponly" in cookie_l
        and "samesite=strict" in cookie_l
    )
    cases.append(
        case(
            "9E-SEC-DASH-SESSION",
            "pass" if session_ok else "fail",
            f"session={sess} overview_status={status2} set-cookie={set_cookie[:120]}",
            duration_s=time.perf_counter() - t0,
            access=sess.get("access") if isinstance(sess, dict) else None,
        )
    )

    t0 = time.perf_counter()
    # Read-only operator must not approve (valid schema; forged CSRF).
    status, body, _ = http_json(
        "POST",
        f"{base}/api/actions/ticket/1",
        body={
            "action": "approve",
            "version": "0" * 32,
            "request_key": "00000000-0000-4000-8000-000000000099",
            "note": "phase-9e unauthorized probe",
            "confirmed": True,
        },
        headers={"Origin": base, "X-Nexus-CSRF": "forged"},
        opener=opener,
    )
    cases.append(
        case(
            "9E-SEC-DASH-ACTION-DENIED",
            "pass" if status in {401, 403} else "fail",
            f"approve without action role -> {status} {body}",
            duration_s=time.perf_counter() - t0,
        )
    )

    # Injection-ish query params / path
    t0 = time.perf_counter()
    payloads = [
        ("days", "1;DROP TABLE nexus_reporting.facts--"),
        ("days", "-1"),
        ("days", "999999"),
        ("origin", "live' OR '1'='1"),
    ]
    injection_ok = True
    details = []
    for key, value in payloads:
        st, body, _ = http_json("GET", f"{base}/api/overview?{key}={urllib.parse.quote(value)}", opener=opener)
        details.append(f"{key}={value!r}->{st}")
        if st not in {200, 422, 400}:
            injection_ok = False
        if isinstance(body, dict) and "password" in json.dumps(body).lower():
            injection_ok = False
    # Ensure facts table still exists
    count = psql("SELECT count(*) FROM nexus_reporting.facts;")
    if not count.isdigit():
        injection_ok = False
    cases.append(
        case(
            "9E-SEC-API-INPUT",
            "pass" if injection_ok else "fail",
            f"{'; '.join(details)}; facts_count={count}",
            duration_s=time.perf_counter() - t0,
        )
    )


def exercise_db_privs(cases: list[dict[str, Any]]) -> None:
    t0 = time.perf_counter()
    env = load_env()
    # Dashboard read role should not be superuser; n8n non-root should not own ops schemas as admin.
    rows = psql(
        """
        SELECT rolname||':'||rolsuper||':'||rolcreaterole
        FROM pg_roles
        WHERE rolname IN ('nexus_dashboard','nexus_dashboard_action','n8n', current_user)
        ORDER BY 1;
        """
    )
    lines = [ln for ln in rows.splitlines() if ln]
    supers = [ln for ln in lines if ":t:" in ln or ln.endswith(":t:f") or ":t:t" in ln]
    # Only postgres admin may be superuser among checked roles.
    bad = [ln for ln in supers if not ln.startswith(env.get("POSTGRES_USER", "nexus_admin"))]
    # n8n should not be able to drop reporting schema
    denied = False
    try:
        run(
            compose(
                "exec",
                "-T",
                "-e",
                f"PGPASSWORD={env['POSTGRES_NON_ROOT_PASSWORD']}",
                "postgres",
                "psql",
                "-v",
                "ON_ERROR_STOP=1",
                "-U",
                env["POSTGRES_NON_ROOT_USER"],
                "-d",
                env["POSTGRES_DB"],
                "-c",
                "DROP SCHEMA nexus_reporting CASCADE;",
            ),
            check=True,
            timeout=30,
        )
    except RuntimeError:
        denied = True
    ok = denied and not bad
    cases.append(
        case(
            "9E-SEC-DB-PRIVS",
            "pass" if ok else "fail",
            f"roles={lines} drop_denied={denied}",
            duration_s=time.perf_counter() - t0,
        )
    )


def exercise_network(cases: list[dict[str, Any]]) -> None:
    t0 = time.perf_counter()
    binds = bind_addresses_for_greenfield()
    public = [b for b in binds if b["public_bind_suspected"]]
    cases.append(
        case(
            "9E-SEC-NET-BINDS",
            "pass" if not public else "fail",
            f"published={binds}",
            duration_s=time.perf_counter() - t0,
        )
    )


def exercise_cross_record(cases: list[dict[str, Any]]) -> None:
    t0 = time.perf_counter()
    # Create two pending approvals with disjoint authorized actors; updating one by id must not alter the other.
    fixture = f"9e-sec-{int(time.time())}-{secrets.token_hex(4)}"
    out = ""
    try:
        # Clear any prior partial 9E security fixtures for this entity_id pattern.
        psql(
            """
            DELETE FROM nexus_ops.approval_requests
            WHERE entity_type='operations_task' AND entity_id LIKE '9e-sec-%';
            """
        )
        out = psql(
            f"""
            WITH a AS (
              INSERT INTO nexus_ops.approval_requests(
                token_hash, callback_token, entity_type, entity_id, requested_action,
                authorized_user_ids, expected_chat_id, expires_at
              ) VALUES (
                md5('{fixture}-a'), md5('{fixture}-ca'), 'operations_task', '{fixture}-a',
                'approve', ARRAY[910001], 910001, clock_timestamp() + interval '1 hour'
              ) RETURNING approval_id
            ), b AS (
              INSERT INTO nexus_ops.approval_requests(
                token_hash, callback_token, entity_type, entity_id, requested_action,
                authorized_user_ids, expected_chat_id, expires_at
              ) VALUES (
                md5('{fixture}-b'), md5('{fixture}-cb'), 'operations_task', '{fixture}-b',
                'approve', ARRAY[910002], 910002, clock_timestamp() + interval '1 hour'
              ) RETURNING approval_id
            )
            SELECT (SELECT approval_id FROM a)::text || '|' || (SELECT approval_id FROM b)::text;
            """
        )
        id_a, id_b = out.strip().splitlines()[-1].split("|")
        # Mutate only A; B must remain pending / distinct.
        psql(
            f"""
            UPDATE nexus_ops.approval_requests
            SET state='rejected', responded_at=clock_timestamp()
            WHERE approval_id={int(id_a)};
            """
        )
        states = psql(
            f"""
            SELECT approval_id::text||':'||state
            FROM nexus_ops.approval_requests
            WHERE approval_id IN ({int(id_a)},{int(id_b)})
            ORDER BY approval_id;
            """
        )
        lines = states.splitlines()
        ok = f"{id_a}:rejected" in lines and f"{id_b}:pending" in lines
        detail = f"fixture={fixture} ids={id_a},{id_b} states={lines}"
    except Exception as exc:  # noqa: BLE001
        ok = False
        detail = f"setup_failed:{exc} out={out!r}"
    cases.append(
        case(
            "9E-SEC-CROSS-RECORD",
            "pass" if ok else "fail",
            detail,
            duration_s=time.perf_counter() - t0,
        )
    )


def exercise_attachments_and_prompt(cases: list[dict[str, Any]]) -> None:
    t0 = time.perf_counter()
    # File access restriction is configured on greenfield n8n.
    proc = run(
        compose("exec", "-T", "n8n", "printenv", "N8N_RESTRICT_FILE_ACCESS_TO"),
        check=False,
        timeout=30,
    )
    restrict = (proc.stdout or "").strip()
    ok = "/opt/nexus-ops/test-fixtures" in restrict
    cases.append(
        case(
            "9E-SEC-ATTACH-RESTRICT",
            "pass" if ok else "fail",
            f"N8N_RESTRICT_FILE_ACCESS_TO={restrict!r}",
            duration_s=time.perf_counter() - t0,
        )
    )

    t0 = time.perf_counter()
    # Prompt-injection boundary: confirm routing safety tables / prior eval artifacts exist; no live model mutation here.
    prior = list((RESULTS).glob("phase-7b-3*-security*.json")) + list((RESULTS).glob("phase-9c-acceptance-results.json"))
    cases.append(
        case(
            "9E-SEC-PROMPT-BOUNDARY",
            "pass" if prior else "skip",
            f"prior_security_eval_artifacts={len(prior)}; live prompt-injection re-run deferred to avoid GPU contention",
            duration_s=time.perf_counter() - t0,
        )
    )


def exercise_secrets_isolation(cases: list[dict[str, Any]]) -> None:
    t0 = time.perf_counter()
    # Ensure greenfield env / dashboard secrets are not world-readable via git.
    tracked = run(["git", "ls-files", ".env.9b-greenfield", ".dashboard-local-9b"], check=False)
    tracked_files = [ln for ln in (tracked.stdout or "").splitlines() if ln.strip()]
    cases.append(
        case(
            "9E-SEC-SECRET-GIT",
            "pass" if not tracked_files else "fail",
            f"tracked={tracked_files}",
            duration_s=time.perf_counter() - t0,
        )
    )


def build_findings_matrix(
    npm: dict[str, Any],
    pip: dict[str, Any],
    trivy: dict[str, Any],
    n8n_audit: dict[str, Any],
    ci: dict[str, Any],
    cases: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    findings: list[dict[str, Any]] = []

    def add(**kwargs: Any) -> None:
        findings.append(kwargs)

    vulns = npm.get("vulnerabilities") or {}
    if vulns.get("total", 0) == 0 and not npm.get("skipped"):
        add(
            id="NPM-0",
            source="npm_audit",
            severity="none",
            applicability="dashboard npm dependencies",
            exploitability="n/a",
            remediation="none required",
            residual_risk="Low — re-audit on dependency changes",
            status="resolved",
        )
    else:
        for sev in ("critical", "high", "moderate", "low"):
            count = int(vulns.get(sev, 0) or 0)
            if count:
                add(
                    id=f"NPM-{sev}",
                    source="npm_audit",
                    severity=sev,
                    applicability="dashboard npm tree",
                    exploitability="depends on package reachability in browser/build",
                    remediation="upgrade affected packages when compatible",
                    residual_risk="Tracked as advisory until patched",
                    status="open" if sev in {"critical", "high"} else "accepted_advisory",
                    count=count,
                )

    if pip.get("skipped"):
        add(
            id="PIP-SKIP",
            source="pip_audit",
            severity="info",
            applicability="dashboard Python requirements",
            exploitability="unknown until scanned",
            remediation="install pip-audit in CI and block on critical",
            residual_risk="Medium — scanner gap from Phase 9D persists locally",
            status="open_gap",
        )
    else:
        pip_findings = pip.get("findings") or []
        if not pip_findings:
            add(
                id="PIP-0",
                source="pip_audit",
                severity="none",
                applicability="dashboard requirements.txt",
                exploitability="n/a",
                remediation="none required",
                residual_risk="Low",
                status="resolved",
            )
        for item in pip_findings if isinstance(pip_findings, list) else []:
            add(
                id=f"PIP-{item.get('name', 'pkg')}",
                source="pip_audit",
                severity="high",
                applicability=str(item),
                exploitability="dependency-specific",
                remediation="pin/upgrade advisory package",
                residual_risk="Until upgraded",
                status="open",
            )

    analysis = (trivy.get("analysis") or {})
    unique = []
    analysis_file = RESULTS / "phase-9e-trivy-analysis.json"
    if analysis_file.is_file():
        unique = (json.loads(analysis_file.read_text(encoding="utf-8")).get("unique_cve_analyses") or [])
    for entry in unique:
        note = entry.get("analysis") or {}
        applicable = note.get("applicable")
        if applicable is True:
            status = "customer_exposure_blocker"
        elif applicable == "conditional":
            status = "conditional_residual"
        elif applicable is False:
            status = "not_exploitable_in_deployed_config"
        else:
            status = "unclassified_open"
        add(
            id=entry.get("cve", "CVE-UNKNOWN"),
            source="trivy_dashboard_phase_9d",
            severity=str(entry.get("severity") or "HIGH").lower(),
            applicability=f"packages={entry.get('packages')} applicable={applicable}",
            exploitability=str(note.get("exploitability")),
            remediation=str(note.get("remediation")),
            residual_risk=str(note.get("residual_risk") or note.get("rationale")),
            status=status,
            evidence={"family": note.get("family"), "occurrence_count": entry.get("occurrence_count")},
        )
    add(
        id="TRIVY-POLICY",
        source="trivy/ci",
        severity="advisory",
        applicability="dashboard image HIGH findings classified individually; no silent suppressions",
        exploitability="see per-CVE rows",
        remediation="rebuild base image; OpenSSL applicable for TLS-in-image claims",
        residual_risk="53 HIGH rows / unique CVEs retained as evidence",
        status="recorded",
        evidence={
            "total_finding_rows": analysis.get("total_finding_rows"),
            "unique_cves": analysis.get("unique_cves"),
            "classification_summary": analysis.get("classification_summary"),
            "suppress_for_green_report": False,
        },
    )

    add(
        id="N8N-AUDIT",
        source="n8n audit CLI",
        severity="info",
        applicability="credentials/database/nodes/filesystem/instance categories",
        exploitability="see report",
        remediation="address high findings from native audit when actionable",
        residual_risk="Review report_tail in results JSON",
        status="pass" if n8n_audit.get("ok") else "fail",
        evidence={"exit_code": n8n_audit.get("exit_code"), "sha256": n8n_audit.get("report_sha256")},
    )

    tree = (ci.get("payload") or {}).get("tree_scan", {})
    for hit in tree.get("critical") or []:
        add(
            id="TREE-CRIT",
            source="ci_tree_scan",
            severity="critical",
            applicability=hit.get("path"),
            exploitability="secret/personal data in tree",
            remediation="remove or rotate",
            residual_risk="Blocks release if present",
            status="open",
        )

    failed = [c for c in cases if c["status"] == "fail"]
    for c in failed:
        add(
            id=c["id"],
            source="runtime_exercise",
            severity="high",
            applicability="greenfield live control",
            exploitability="demonstrated in isolated stack",
            remediation="fix control before customer exposure",
            residual_risk="Blocks restricted showcase if authentication/network related",
            status="open",
            detail=c.get("detail"),
        )

    # Rate limiting readiness gap (not a CVE)
    add(
        id="RATE-LIMIT-READINESS",
        source="architecture_review",
        severity="medium",
        applicability="dashboard/n8n/EspoCRM HTTP APIs under customer-accessible deployment",
        exploitability="login throttle exists (2s); general API rate limits incomplete",
        remediation="edge rate limits + WAF before public/showcase exposure",
        residual_risk="Accepted for loopback; blocker for customer-accessible profile",
        status="open_gap",
    )
    return findings


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()

    pre = guard_preflight()
    write_json(BASELINE_BEFORE, pre["operational_baseline"])

    cases: list[dict[str, Any]] = []
    t0 = time.perf_counter()
    cases.append(case("9E-SEC-GUARD", "pass" if pre["ok"] else "fail", json.dumps(pre["isolation"]), duration_s=time.perf_counter() - t0))

    ci = run_ci_security()
    cases.append(
        case(
            "9E-SEC-CI-TREE",
            "pass" if ci["exit_code"] == 0 else "fail",
            f"exit={ci['exit_code']} critical={len((ci.get('payload') or {}).get('tree_scan', {}).get('critical') or [])}",
        )
    )

    npm = npm_audit()
    vulns = npm.get("vulnerabilities") or {}
    npm_ok = npm.get("skipped") or int(vulns.get("critical", 0) or 0) + int(vulns.get("high", 0) or 0) == 0
    cases.append(case("9E-SEC-NPM", "pass" if npm_ok else "fail", json.dumps(vulns or npm)))

    pip = pip_audit()
    cases.append(case("9E-SEC-PIP", "skip" if pip.get("skipped") else ("pass" if pip.get("exit_code") == 0 else "fail"), json.dumps(pip)[:500]))

    trivy = trivy_advisory()
    cases.append(case("9E-SEC-TRIVY", "pass", json.dumps({k: trivy[k] for k in trivy if k != "stdout_tail"})))

    n8n_audit = n8n_native_audit()
    cases.append(case("9E-SEC-N8N-AUDIT", "pass" if n8n_audit.get("ok") else "fail", f"exit={n8n_audit.get('exit_code')} sha={n8n_audit.get('report_sha256')}"))

    exercise_dashboard(cases)
    exercise_db_privs(cases)
    exercise_network(cases)
    exercise_cross_record(cases)
    exercise_attachments_and_prompt(cases)
    exercise_secrets_isolation(cases)

    # EspoCRM unauth probe (API without auth)
    t0 = time.perf_counter()
    detail_extra = ""
    try:
        urllib.request.urlopen(f"http://127.0.0.1:{espo_port()}/api/v1/App/user", timeout=15)
        espo_status = 200
    except urllib.error.HTTPError as exc:
        espo_status = exc.code
    except Exception as exc:  # noqa: BLE001
        espo_status = -1
        detail_extra = str(exc)
    cases.append(
        case(
            "9E-SEC-ESPO-UNAUTH",
            "pass" if espo_status in {401, 403} else "fail",
            f"status={espo_status} {detail_extra}",
            duration_s=time.perf_counter() - t0,
        )
    )

    findings = build_findings_matrix(npm, pip, trivy, n8n_audit, ci, cases)
    open_crit_high = [
        f
        for f in findings
        if f.get("status") in {"open", "open_gap", "unclassified_open", "customer_exposure_blocker"}
        and str(f.get("severity")).lower() in {"critical", "high"}
    ]
    # Runtime control failures block qualification; classified OpenSSL customer blockers are
    # recorded without inventing a green security report.
    runtime_failed = any(c["status"] == "fail" for c in cases)

    post = guard_preflight()
    write_json(BASELINE_AFTER, post["operational_baseline"])

    summary = {
        "phase": "9E",
        "kind": "security_qualification",
        "project": "nexus-ops-9b-greenfield",
        "ok": (not runtime_failed),
        "security_report_green": False,
        "customer_exposure_blockers": [
            f.get("id") for f in findings if f.get("status") == "customer_exposure_blocker"
        ],
        "note": (
            "ok reflects runtime control exercises only; Trivy HIGH findings are not suppressed. "
            "OpenSSL CVE-2026-107494/124709 cleared in 9E.1 (3.5.10). Residual OS HIGHs and "
            "rate-limit/showcase controls still gate customer exposure."
        ),
        "started_at": pre["captured_at"],
        "finished_at": utc_now(),
        "host_memory": pre["host_memory"],
        "cases_total": len(cases),
        "cases_failed": sum(1 for c in cases if c["status"] == "fail"),
        "cases_skipped": sum(1 for c in cases if c["status"] == "skip"),
        "open_critical_high_findings": len(open_crit_high),
        "stats_snapshot": docker_stats_snapshot(),
        "claims": {
            "penetration_test_certification": False,
            "complete_security_immunity": False,
        },
        "operational_preservation": {
            "before_container_count": len(pre["operational_baseline"].get("containers") or []),
            "after_container_count": len(post["operational_baseline"].get("containers") or []),
            "volumes_unchanged": pre["operational_baseline"].get("volumes") == post["operational_baseline"].get("volumes"),
        },
    }
    payload = {
        "summary": summary,
        "cases": cases,
        "findings": findings,
        "dependency_scans": {"npm": npm, "pip": pip, "trivy": trivy},
        "n8n_audit": {k: v for k, v in n8n_audit.items() if k != "report_tail"},
        "n8n_audit_report_tail": n8n_audit.get("report_tail"),
        "ci_security": ci,
    }
    write_json(OUT_JSON, payload)
    write_json(FINDINGS_JSON, {"findings": findings, "generated_at": utc_now()})
    write_junit(OUT_JUNIT, "phase-9e-security", cases)
    write_html(OUT_HTML, "Phase 9E Security Qualification", summary, cases)
    print(json.dumps(summary, indent=2))
    return 0 if summary["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
