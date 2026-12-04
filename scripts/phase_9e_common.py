"""Shared helpers for Phase 9E security / reliability / DR runners (greenfield only)."""
from __future__ import annotations

import json
import os
import re
import statistics
import subprocess
import sys
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from http.cookiejar import CookieJar
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from docker_resource_guard import (  # noqa: E402
    DockerGuardError,
    assert_greenfield_project,
    capture_operational_baseline,
    greenfield_compose_argv,
)

PROJECT = "nexus-ops-9b-greenfield"
ENV_FILE = ".env.9b-greenfield"
COMPOSE_FILE = "compose.greenfield-9b.yaml"
OWNER_EMAIL = "greenfield-owner@example.com"
OWNER_PASSWORD = "Greenfield-Owner-9b!"
RESULTS = ROOT / "eval" / "results"

# Host free-RAM floors for longer / heavier exercises (GiB). Below these, abort or shorten.
SOAK_FOUR_HOUR_MIN_FREE_GIB = 4.0
DR_FULL_RESTORE_MIN_FREE_GIB = 3.0
SOAK_PREFLIGHT_MIN_FREE_GIB = 1.0

# Abort soak if monitored foreign projects show sustained contention / degradation.
FOREIGN_PREFIXES = (
    "nexus-ops-",  # operational NEXUS OPS (filtered below to exclude greenfield/ci/dr)
    "atlas-",
    "titan-",
    "forge-",
)
# Sustained CPU % on a single foreign container triggers abort (docker stats).
FOREIGN_CPU_ABORT_PCT = 90.0
FOREIGN_MEM_ABORT_PCT = 95.0
# Consecutive monitor samples with degraded foreign state before abort.
FOREIGN_DEGRADE_SAMPLES = 2


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def load_env() -> dict[str, str]:
    env: dict[str, str] = {}
    path = ROOT / ENV_FILE
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        if not line or line.strip().startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        env[key.strip()] = value.strip().strip("'").strip('"')
    return env


def compose(*args: str) -> list[str]:
    return ["docker", *greenfield_compose_argv(*args)]


def run(
    argv: list[str],
    *,
    check: bool = True,
    timeout: int | None = 300,
    input_text: str | None = None,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        argv,
        cwd=ROOT,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        input=input_text,
        timeout=timeout,
        check=False,
        env=env,
    )
    if check and proc.returncode != 0:
        raise RuntimeError(
            f"Command failed ({proc.returncode}): {' '.join(argv)}\n"
            f"stdout: {(proc.stdout or '')[-2000:]}\nstderr: {(proc.stderr or '')[-2000:]}"
        )
    return proc


def psql(sql: str, *, tuples_only: bool = True) -> str:
    env = load_env()
    admin = env.get("POSTGRES_USER", "nexus_admin")
    database = env.get("POSTGRES_DB", "n8n")
    flags = ["-v", "ON_ERROR_STOP=1"]
    if tuples_only:
        flags.extend(["-Atq"])
    proc = run(
        compose("exec", "-T", "postgres", "psql", *flags, "-U", admin, "-d", database, "-f", "-"),
        input_text=sql,
        check=True,
        timeout=120,
    )
    return (proc.stdout or "").strip()


def n8n_port() -> str:
    return load_env().get("N8N_HOST_PORT", "5779")


def dashboard_port() -> str:
    return load_env().get("DASHBOARD_HOST_PORT", "5790")


def espo_port() -> str:
    return load_env().get("ESPOCRM_HOST_PORT", "5780")


def dashboard_password() -> str:
    path = ROOT / ".dashboard-local-9b" / "operator-password.txt"
    return path.read_text(encoding="utf-8").strip()


def host_memory_gib() -> dict[str, float]:
    """Best-effort host physical memory (Windows CIM / Linux /proc)."""
    if os.name == "nt":
        shell = (
            "$os=Get-CimInstance Win32_OperatingSystem; "
            "[pscustomobject]@{FreeGB=[math]::Round($os.FreePhysicalMemory/1MB,3);"
            "TotalGB=[math]::Round($os.TotalVisibleMemorySize/1MB,3)} | ConvertTo-Json -Compress"
        )
        proc = subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", shell],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
        data = json.loads(proc.stdout.strip() or "{}")
        return {"free_gib": float(data.get("FreeGB", 0)), "total_gib": float(data.get("TotalGB", 0))}
    meminfo = Path("/proc/meminfo").read_text(encoding="utf-8")
    vals = {}
    for line in meminfo.splitlines():
        key, raw = line.split(":", 1)
        vals[key] = int(raw.strip().split()[0]) / (1024 * 1024)
    return {"free_gib": vals.get("MemAvailable", vals.get("MemFree", 0.0)), "total_gib": vals.get("MemTotal", 0.0)}


def _parse_pct(raw: str) -> float:
    try:
        return float(str(raw).replace("%", "").strip() or "0")
    except ValueError:
        return 0.0


def is_monitored_foreign_container(name: str) -> bool:
    """Operational NEXUS OPS, ATLAS, TITAN, or Forge — never greenfield/ci/dr disposables."""
    if "9b-greenfield" in name or "9d-ci" in name or name.startswith("nexus-ops-dr-") or "7b3e" in name:
        return False
    if name.startswith("nexus-ops-"):
        return True
    return any(name.startswith(p) for p in ("atlas-", "titan-", "forge-"))


def docker_stats_snapshot(*, include_foreign: bool = True) -> list[dict[str, str]]:
    proc = run(
        [
            "docker",
            "stats",
            "--no-stream",
            "--format",
            "{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}\t{{.BlockIO}}",
        ],
        check=False,
        timeout=60,
    )
    rows = []
    for line in (proc.stdout or "").splitlines():
        parts = line.split("\t")
        if len(parts) < 6:
            continue
        name = parts[0]
        greenfield = "9b-greenfield" in name
        foreign = is_monitored_foreign_container(name)
        if not greenfield and not (include_foreign and foreign) and "nexus-ops" not in name:
            continue
        rows.append(
            {
                "name": name,
                "cpu": parts[1],
                "mem_usage": parts[2],
                "mem_perc": parts[3],
                "net_io": parts[4],
                "block_io": parts[5],
                "cpu_pct": _parse_pct(parts[1]),
                "mem_pct": _parse_pct(parts[3]),
                "greenfield": greenfield,
                "foreign": foreign,
                "operational": name.startswith("nexus-ops-")
                and "9b-greenfield" not in name
                and "7b3e" not in name
                and "9d-ci" not in name
                and not name.startswith("nexus-ops-dr-"),
            }
        )
    return rows


_ONESHOT_NAME_HINTS = (
    "-init",
    "-migrate",
    "gpu-bench",
    "artifact-init",
    "lake-init",
    "embedding-model",
)


def _looks_like_oneshot(name: str) -> bool:
    lower = name.lower()
    return any(hint in lower for hint in _ONESHOT_NAME_HINTS)


_NONCRITICAL_FOREIGN_HINTS = (
    "exporter",
    "grafana",
    "prometheus",
    "tempo",
    "otel",
    "mailpit",
    "caddy",
)


def _looks_like_noncritical_sidecar(name: str) -> bool:
    lower = name.lower()
    return any(hint in lower for hint in _NONCRITICAL_FOREIGN_HINTS)


def foreign_stack_health() -> dict[str, Any]:
    """Read-only health of *running* ops / ATLAS / TITAN / Forge for soak abort decisions.

    Historical exited one-shots (migrate/init/bench) are ignored — they are not live
    contention. Live Restarting/unhealthy/dead states on monitored running containers count.
    Metrics/sidecars (exporters, grafana, …) are recorded but do not abort soak by themselves.
    """
    proc = run(
        ["docker", "ps", "--format", "{{.Names}}\t{{.Status}}"],
        check=False,
        timeout=30,
    )
    monitored: list[dict[str, Any]] = []
    degraded: list[dict[str, Any]] = []
    degraded_noncritical: list[dict[str, Any]] = []
    for line in (proc.stdout or "").splitlines():
        name, _, status = line.partition("\t")
        if not is_monitored_foreign_container(name):
            continue
        if _looks_like_oneshot(name):
            continue
        status_l = status.lower()
        bad = any(token in status_l for token in ("restarting", "dead", "unhealthy", "oom"))
        row = {"name": name, "status": status, "degraded": bad}
        monitored.append(row)
        if bad:
            if _looks_like_noncritical_sidecar(name):
                degraded_noncritical.append(row)
            else:
                degraded.append(row)
    stats = [r for r in docker_stats_snapshot(include_foreign=True) if r.get("foreign")]
    hot = [
        r
        for r in stats
        if float(r.get("cpu_pct") or 0) >= FOREIGN_CPU_ABORT_PCT
        or float(r.get("mem_pct") or 0) >= FOREIGN_MEM_ABORT_PCT
    ]
    return {
        "monitored_count": len(monitored),
        "degraded": degraded,
        "degraded_noncritical": degraded_noncritical,
        "resource_hot": hot,
        "ok": not degraded and not hot,
        "thresholds": {
            "cpu_abort_pct": FOREIGN_CPU_ABORT_PCT,
            "mem_abort_pct": FOREIGN_MEM_ABORT_PCT,
            "degrade_samples": FOREIGN_DEGRADE_SAMPLES,
            "four_hour_min_free_gib": SOAK_FOUR_HOUR_MIN_FREE_GIB,
            "preflight_min_free_gib": SOAK_PREFLIGHT_MIN_FREE_GIB,
        },
        "policy": (
            "running_containers_only; oneshot init/migrate/bench ignored; "
            "exporter/grafana/prometheus sidecars non-aborting"
        ),
    }


def abort_conditions_snapshot() -> dict[str, Any]:
    mem = host_memory_gib()
    foreign = foreign_stack_health()
    reasons: list[str] = []
    if mem["free_gib"] < SOAK_PREFLIGHT_MIN_FREE_GIB:
        reasons.append(f"free_ram_below_preflight:{mem['free_gib']:.2f}GiB")
    if mem["free_gib"] < SOAK_FOUR_HOUR_MIN_FREE_GIB:
        reasons.append(f"free_ram_below_four_hour_floor:{mem['free_gib']:.2f}GiB")
    if foreign["degraded"]:
        names = ",".join(d["name"] for d in foreign["degraded"][:8])
        reasons.append(f"foreign_degraded:{names}")
    if foreign["resource_hot"]:
        names = ",".join(r["name"] for r in foreign["resource_hot"][:8])
        reasons.append(f"foreign_resource_hot:{names}")
    return {
        "host_memory": mem,
        "foreign": foreign,
        "block_four_hour": bool(
            mem["free_gib"] < SOAK_FOUR_HOUR_MIN_FREE_GIB
            or foreign["degraded"]
            or foreign["resource_hot"]
        ),
        "abort_preflight": mem["free_gib"] < SOAK_PREFLIGHT_MIN_FREE_GIB,
        "reasons": reasons,
        "captured_at": utc_now(),
    }


def guard_preflight() -> dict[str, Any]:
    assert_greenfield_project(PROJECT)
    isolation = __import__("docker_resource_guard", fromlist=["assert_greenfield_isolation"]).assert_greenfield_isolation()
    baseline = capture_operational_baseline()
    mem = host_memory_gib()
    return {
        "ok": isolation.get("ok", False),
        "isolation": isolation,
        "operational_baseline": baseline,
        "host_memory": mem,
        "captured_at": utc_now(),
    }


def write_json(path: Path, payload: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2, default=str) + "\n", encoding="utf-8")


def write_junit(path: Path, suite_name: str, cases: list[dict[str, Any]]) -> None:
    suite = ET.Element(
        "testsuite",
        name=suite_name,
        tests=str(len(cases)),
        failures=str(sum(1 for c in cases if c.get("status") == "fail")),
        skipped=str(sum(1 for c in cases if c.get("status") == "skip")),
        timestamp=utc_now(),
    )
    for case in cases:
        el = ET.SubElement(
            suite,
            "testcase",
            classname=suite_name,
            name=case.get("id", case.get("name", "case")),
            time=f"{float(case.get('duration_s', 0.0)):.3f}",
        )
        status = case.get("status", "pass")
        if status == "fail":
            fail = ET.SubElement(el, "failure", message=case.get("detail", "failed")[:500])
            fail.text = case.get("detail", "")
        elif status == "skip":
            ET.SubElement(el, "skipped", message=case.get("detail", "skipped")[:500])
    tree = ET.ElementTree(suite)
    path.parent.mkdir(parents=True, exist_ok=True)
    tree.write(path, encoding="utf-8", xml_declaration=True)


def write_html(path: Path, title: str, summary: dict[str, Any], cases: list[dict[str, Any]]) -> None:
    rows = []
    for case in cases:
        status = case.get("status", "pass")
        color = {"pass": "#0a7", "fail": "#c33", "skip": "#888"}.get(status, "#444")
        rows.append(
            f"<tr><td>{case.get('id','')}</td><td style='color:{color}'>{status}</td>"
            f"<td>{case.get('duration_s',0):.2f}s</td><td>{_html(case.get('detail',''))}</td></tr>"
        )
    body = f"""<!DOCTYPE html><html><head><meta charset="utf-8"><title>{_html(title)}</title>
<style>body{{font-family:Segoe UI,sans-serif;margin:2rem}} table{{border-collapse:collapse;width:100%}}
td,th{{border:1px solid #ddd;padding:.4rem;text-align:left}} th{{background:#f4f4f4}}
pre{{background:#f7f7f7;padding:1rem;overflow:auto}}</style></head><body>
<h1>{_html(title)}</h1>
<pre>{_html(json.dumps(summary, indent=2, default=str))}</pre>
<table><thead><tr><th>Case</th><th>Status</th><th>Duration</th><th>Detail</th></tr></thead>
<tbody>{''.join(rows)}</tbody></table></body></html>"""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(body, encoding="utf-8")


def _html(value: Any) -> str:
    return (
        str(value)
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def http_json(
    method: str,
    url: str,
    *,
    body: dict | None = None,
    headers: dict[str, str] | None = None,
    opener: urllib.request.OpenerDirector | None = None,
    timeout: float = 20,
) -> tuple[int, Any, dict[str, str]]:
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    for key, value in (headers or {}).items():
        req.add_header(key, value)
    open_fn = opener.open if opener else urllib.request.urlopen
    try:
        with open_fn(req, timeout=timeout) as resp:
            raw = resp.read()
            payload: Any
            try:
                payload = json.loads(raw.decode() or "null")
            except json.JSONDecodeError:
                payload = raw.decode(errors="replace")
            return resp.status, payload, dict(resp.headers.items())
    except urllib.error.HTTPError as exc:
        raw = exc.read()
        try:
            payload = json.loads(raw.decode() or "null")
        except json.JSONDecodeError:
            payload = raw.decode(errors="replace")
        return exc.code, payload, dict(exc.headers.items()) if exc.headers else {}


def dashboard_login(*, password: str | None = None) -> urllib.request.OpenerDirector:
    base = f"http://127.0.0.1:{dashboard_port()}"
    jar = CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    pwd = password if password is not None else dashboard_password()
    # Respect login throttle.
    time.sleep(2.2)
    status, _, _ = http_json(
        "POST",
        f"{base}/api/session",
        body={"password": pwd},
        headers={"Origin": base},
        opener=opener,
    )
    if status != 204:
        raise RuntimeError(f"dashboard login failed: {status}")
    return opener


def n8n_auth_cookie() -> str:
    body = json.dumps({"emailOrLdapLoginId": OWNER_EMAIL, "password": OWNER_PASSWORD}).encode()
    last: Exception | None = None
    for attempt in range(6):
        req = urllib.request.Request(
            f"http://127.0.0.1:{n8n_port()}/rest/login",
            data=body,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                for header in resp.headers.get_all("Set-Cookie") or []:
                    if header.startswith("n8n-auth="):
                        return header.split(";", 1)[0]
        except urllib.error.HTTPError as exc:
            last = exc
            if exc.code == 429:
                time.sleep(2.5 * (attempt + 1))
                continue
            raise
    raise RuntimeError(f"n8n login failed: {last}")


def percentile(values: list[float], p: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    if len(ordered) == 1:
        return ordered[0]
    k = (len(ordered) - 1) * (p / 100.0)
    f = int(k)
    c = min(f + 1, len(ordered) - 1)
    if f == c:
        return ordered[f]
    return ordered[f] + (ordered[c] - ordered[f]) * (k - f)


def latency_summary(samples_ms: list[float]) -> dict[str, float]:
    if not samples_ms:
        return {"count": 0, "p50_ms": 0, "p95_ms": 0, "p99_ms": 0, "mean_ms": 0, "max_ms": 0}
    return {
        "count": len(samples_ms),
        "p50_ms": round(percentile(samples_ms, 50), 2),
        "p95_ms": round(percentile(samples_ms, 95), 2),
        "p99_ms": round(percentile(samples_ms, 99), 2),
        "mean_ms": round(statistics.fmean(samples_ms), 2),
        "max_ms": round(max(samples_ms), 2),
    }


def greenfield_restart_count() -> dict[str, int]:
    proc = run(
        ["docker", "ps", "-a", "--filter", f"label=com.docker.compose.project={PROJECT}", "--format", "{{.Names}}\t{{.Status}}"],
        check=False,
        timeout=30,
    )
    out: dict[str, int] = {}
    for line in (proc.stdout or "").splitlines():
        name, _, status = line.partition("\t")
        # Docker does not always expose restart count in Status; use inspect.
        insp = run(
            ["docker", "inspect", "-f", "{{.RestartCount}}", name],
            check=False,
            timeout=15,
        )
        try:
            out[name] = int((insp.stdout or "0").strip() or "0")
        except ValueError:
            out[name] = 0
    return out


def bind_addresses_for_greenfield() -> list[dict[str, Any]]:
    proc = run(
        ["docker", "ps", "--filter", f"label=com.docker.compose.project={PROJECT}", "--format", "{{.Names}}\t{{.Ports}}"],
        check=False,
        timeout=30,
    )
    rows = []
    for line in (proc.stdout or "").splitlines():
        name, _, ports = line.partition("\t")
        public = bool(re.search(r"(?<!127\.0\.0\.1:)0\.0\.0\.0:|(?<!127\.0\.0\.1:)\[::\]:", ports))
        rows.append({"name": name, "ports": ports, "public_bind_suspected": public})
    return rows
