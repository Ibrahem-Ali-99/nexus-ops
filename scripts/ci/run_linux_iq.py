#!/usr/bin/env python3
"""Independent Linux IQ against disposable project nexus-ops-9d-ci (no operational resources).

Tier B: packaging, secrets init, compose up, migrations, invariants, workflow bootstrap,
n8n/EspoCRM/dashboard health (full mode). Does NOT pull qwen3:8b and does NOT claim
reference-model acceptance.

Modes:
  (default)  Full IQ including container builds and service health
  --quick    Postgres + migrations + invariants + bootstrap prepare only
"""
from __future__ import annotations

import hashlib
import json
import os
import secrets
import subprocess
import sys
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from docker_resource_guard import (  # noqa: E402
    assert_ci_project,
    capture_operational_baseline,
)

PROJECT = "nexus-ops-9d-ci"
ENV_FILE = ".env.9d-ci"
COMPOSE_FILE = "compose.ci-iq.yaml"
OUT = ROOT / "eval" / "results" / "phase-9d-linux-iq.json"
OPS_VOLUMES = {
    "nexus-ops-postgres-data",
    "nexus-ops-n8n-data",
    "nexus-ops-ollama-models",
    "nexus-ops-espocrm-data",
    "nexus-ops-espocrm-db-data",
}


def run(cmd: list[str], *, timeout: int = 1200, check: bool = True, input_text: str | None = None) -> subprocess.CompletedProcess:
    print("+", " ".join(cmd), flush=True)
    proc = subprocess.run(
        cmd,
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=timeout,
        input=input_text,
    )
    if check and proc.returncode != 0:
        raise RuntimeError(
            f"Command failed ({proc.returncode}): {' '.join(cmd)}\n"
            f"stdout:\n{(proc.stdout or '')[-2000:]}\nstderr:\n{(proc.stderr or '')[-2000:]}"
        )
    return proc


def compose(*args: str) -> list[str]:
    assert_ci_project(PROJECT)
    return [
        "docker",
        "compose",
        "--project-name",
        PROJECT,
        "--env-file",
        ENV_FILE,
        "-f",
        COMPOSE_FILE,
        *args,
    ]


def load_env() -> dict[str, str]:
    values: dict[str, str] = {}
    path = ROOT / ENV_FILE
    if not path.is_file():
        return values
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        values[key.strip()] = value.strip()
    return values


def http_ok(url: str, timeout: float = 3.0) -> bool:
    try:
        with urllib.request.urlopen(url, timeout=timeout) as resp:
            return 200 <= resp.status < 400
    except Exception:
        return False


def wait_compose_healthy(service: str, timeout_sec: int = 600) -> str:
    deadline = time.time() + timeout_sec
    last = "unknown"
    while time.time() < deadline:
        cid = run(
            [
                "docker",
                "ps",
                "-q",
                "--filter",
                f"label=com.docker.compose.project={PROJECT}",
                "--filter",
                f"label=com.docker.compose.service={service}",
            ],
            check=False,
        ).stdout.strip()
        if not cid:
            last = "missing"
            time.sleep(5)
            continue
        status = run(
            [
                "docker",
                "inspect",
                "--format",
                "{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}",
                cid,
            ],
            check=False,
        ).stdout.strip() or "unknown"
        last = status
        if status.lower() == "healthy" or (status.lower() == "running" and service == "espocrm"):
            # EspoCRM image may lack a healthcheck; treat running + HTTP as success later.
            if service != "espocrm" or status.lower() == "healthy":
                return status
            if status.lower() == "running":
                return status
        time.sleep(5)
    raise TimeoutError(f"Service {service} not healthy within {timeout_sec}s (last={last})")


def init_dashboard_local(env: dict[str, str]) -> dict:
    local = ROOT / ".dashboard-local-9d"
    runtime = local / "runtime"
    runtime.mkdir(parents=True, exist_ok=True)
    operator_password = secrets.token_hex(24)
    database_password = secrets.token_hex(32)
    salt = secrets.token_bytes(16)
    dk = hashlib.pbkdf2_hmac("sha256", operator_password.encode(), salt, 600000, dklen=32)
    (local / "operator-password.txt").write_text(operator_password, encoding="utf-8")
    (runtime / "operator-verifier").write_text(f"{salt.hex()}:{dk.hex()}", encoding="utf-8")
    (runtime / "database-password").write_text(database_password, encoding="utf-8")
    admin = env.get("POSTGRES_USER", "nexus_admin")
    database = env.get("POSTGRES_DB", "n8n")
    sql = f"ALTER ROLE nexus_dashboard LOGIN PASSWORD '{database_password}';\n"
    run(
        compose("exec", "-T", "postgres", "psql", "-v", "ON_ERROR_STOP=1", "-U", admin, "-d", database, "-f", "-"),
        input_text=sql,
    )
    return {"runtime": str(runtime)}


def docker_df_note() -> str:
    proc = run(["docker", "system", "df"], check=False, timeout=60)
    return ((proc.stdout or "") + (proc.stderr or ""))[-1500:]


def main() -> int:
    quick = "--quick" in sys.argv
    started = time.time()
    before = capture_operational_baseline()
    steps: list[dict] = []
    commands: list[str] = []

    def record(name: str, ok: bool, detail: str = "", duration_s: float = 0.0) -> None:
        steps.append({"step": name, "ok": ok, "detail": detail[:1500], "duration_s": duration_s})
        print(f"[{'PASS' if ok else 'FAIL'}] {name} ({duration_s:.1f}s)", flush=True)

    def tracked(cmd: list[str], **kwargs) -> subprocess.CompletedProcess:
        commands.append(" ".join(cmd))
        return run(cmd, **kwargs)

    def tracked_with_retries(cmd: list[str], *, attempts: int = 5, sleep_s: float = 20.0, **kwargs) -> subprocess.CompletedProcess:
        """Retry transient registry failures (e.g. HTTP 429) without weakening assertions."""
        last_exc: Exception | None = None
        for attempt in range(1, attempts + 1):
            try:
                return tracked(cmd, **kwargs)
            except Exception as exc:  # noqa: BLE001 - retry gate for compose/build only
                last_exc = exc
                text = str(exc)
                transient = any(token in text for token in ("429", "Too Many Requests", "toomanyrequests", "EOF", "connection reset"))
                if not transient or attempt >= attempts:
                    raise
                print(f"transient build/pull failure (attempt {attempt}/{attempts}); sleeping {sleep_s}s", flush=True)
                time.sleep(sleep_s)
        assert last_exc is not None
        raise last_exc

    try:
        t0 = time.time()
        tracked([sys.executable, str(ROOT / "scripts" / "ci" / "init_ci_env.py"), "--force"])
        env = load_env()
        record("init_env", True, duration_s=time.time() - t0)

        t0 = time.time()
        tracked([sys.executable, str(ROOT / "scripts" / "package_phase_9d_release.py")], timeout=600)
        pkg = json.loads((ROOT / "eval" / "results" / "phase-9d-release-candidate.json").read_text(encoding="utf-8"))
        if not pkg.get("ok") or pkg.get("personal_mail_remaining_in_candidate"):
            raise RuntimeError(f"release packaging failed: {pkg}")
        record(
            "release_packaging",
            True,
            detail=f"files={pkg.get('file_count')} personal_mail_remaining={pkg.get('personal_mail_remaining_in_candidate')}",
            duration_s=time.time() - t0,
        )

        t0 = time.time()
        tracked(compose("config", "--quiet"))
        record("compose_config", True, duration_s=time.time() - t0)

        t0 = time.time()
        tracked(compose("up", "-d", "postgres"), timeout=600)
        record("postgres_up", True, duration_s=time.time() - t0)

        t0 = time.time()
        for _ in range(60):
            probe = run(
                compose("exec", "-T", "postgres", "pg_isready", "-U", env.get("POSTGRES_USER", "nexus_admin"), "-d", env.get("POSTGRES_DB", "n8n")),
                check=False,
            )
            if probe.returncode == 0:
                break
            time.sleep(2)
        else:
            raise RuntimeError("postgres not ready")
        record("postgres_ready", True, duration_s=time.time() - t0)

        t0 = time.time()
        mig = ROOT / "scripts" / "apply_nexus_ops_migrations_greenfield.py"
        mig_env = {
            **os.environ,
            "NEXUS_OPS_ENV_FILE": ENV_FILE,
            "NEXUS_OPS_COMPOSE_FILE": COMPOSE_FILE,
            "NEXUS_OPS_COMPOSE_PROJECT": PROJECT,
        }
        proc = subprocess.run(
            [sys.executable, str(mig)],
            cwd=ROOT,
            env=mig_env,
            capture_output=True,
            text=True,
            timeout=600,
        )
        commands.append(f"{sys.executable} {mig}")
        if proc.returncode != 0:
            raise RuntimeError(proc.stderr or proc.stdout or "migration failed")
        record("migrations", True, detail=(proc.stdout or "")[-400:], duration_s=time.time() - t0)

        t0 = time.time()
        inv = (ROOT / "tests" / "phase-9d-ci-invariants.sql").read_text(encoding="utf-8")
        proc = subprocess.run(
            compose("exec", "-T", "postgres", "psql", "-v", "ON_ERROR_STOP=1", "-U", env.get("POSTGRES_USER", "nexus_admin"), "-d", env.get("POSTGRES_DB", "n8n"), "-f", "-"),
            cwd=ROOT,
            input=inv,
            text=True,
            capture_output=True,
            timeout=120,
        )
        commands.append("psql phase-9d-ci-invariants.sql")
        if proc.returncode != 0:
            raise RuntimeError(
                f"invariants rc={proc.returncode}\nstdout={(proc.stdout or '')[-1500:]}\n"
                f"stderr={(proc.stderr or '')[-1500:]}"
            )
        record("greenfield_invariants", True, duration_s=time.time() - t0)

        t0 = time.time()
        tracked([sys.executable, str(ROOT / "scripts" / "bootstrap_n8n_workflows.py"), "prepare"], timeout=300)
        record("workflow_bootstrap_prepare", True, duration_s=time.time() - t0)

        t0 = time.time()
        tracked([sys.executable, str(ROOT / "scripts" / "ci" / "validate_workflow_graph.py")])
        record("workflow_graph_validation", True, duration_s=time.time() - t0)

        t0 = time.time()
        tracked([sys.executable, str(ROOT / "scripts" / "bootstrap_n8n_workflows.py"), "prepare"], timeout=300)
        tracked([sys.executable, str(ROOT / "scripts" / "bootstrap_n8n_workflows.py"), "prepare"], timeout=300)
        record("bootstrap_idempotency_prepare", True, duration_s=time.time() - t0)

        if quick:
            record("n8n_health", True, detail="skipped (--quick)", duration_s=0)
            record("espocrm_init", True, detail="skipped (--quick)", duration_s=0)
            record("dashboard_availability", True, detail="skipped (--quick)", duration_s=0)
        else:
            n8n_port = env.get("N8N_HOST_PORT", "5879")
            espo_port = env.get("ESPOCRM_HOST_PORT", "5880")
            dash_port = env.get("DASHBOARD_HOST_PORT", "5890")

            t0 = time.time()
            tracked_with_retries(compose("up", "-d", "--build", "n8n"), timeout=2400)
            wait_compose_healthy("n8n", 900)
            healthy = False
            for _ in range(90):
                if http_ok(f"http://127.0.0.1:{n8n_port}/healthz"):
                    healthy = True
                    break
                time.sleep(2)
            record("n8n_health", healthy, detail=f"port={n8n_port}", duration_s=time.time() - t0)
            if not healthy:
                raise RuntimeError("n8n healthz failed")

            t0 = time.time()
            tracked_with_retries(compose("--profile", "crm", "up", "-d", "--build", "espocrm-db", "espocrm"), timeout=2400)
            wait_compose_healthy("espocrm-db", 600)
            wait_compose_healthy("espocrm", 900)
            espo_ok = False
            for _ in range(90):
                if http_ok(f"http://127.0.0.1:{espo_port}/"):
                    espo_ok = True
                    break
                time.sleep(2)
            record("espocrm_init", espo_ok, detail=f"port={espo_port}", duration_s=time.time() - t0)
            if not espo_ok:
                raise RuntimeError("EspoCRM HTTP probe failed")

            t0 = time.time()
            (ROOT / ".dashboard-local-9d" / "runtime").mkdir(parents=True, exist_ok=True)
            dash_init = init_dashboard_local(env)
            tracked_with_retries(compose("--profile", "dashboard", "up", "-d", "--build", "dashboard"), timeout=1800)
            # Prefer compose health, then host-published HTTP probe.
            try:
                wait_compose_healthy("dashboard", 300)
            except TimeoutError:
                pass
            dash_ok = False
            last_logs = ""
            for _ in range(90):
                if http_ok(f"http://127.0.0.1:{dash_port}/healthz"):
                    dash_ok = True
                    break
                time.sleep(2)
            if not dash_ok:
                logs = run(compose("--profile", "dashboard", "logs", "--no-color", "--tail", "80", "dashboard"), check=False)
                last_logs = ((logs.stdout or "") + (logs.stderr or ""))[-1500:]
            record(
                "dashboard_availability",
                dash_ok,
                detail=f"port={dash_port} runtime={dash_init.get('runtime')} logs={last_logs}",
                duration_s=time.time() - t0,
            )
            if not dash_ok:
                raise RuntimeError(f"dashboard healthz failed; logs={last_logs}")

        ok = all(s["ok"] for s in steps)
    except Exception as exc:
        record("fatal", False, detail=str(exc))
        print(str(exc), flush=True)
        ok = False
    finally:
        after = capture_operational_baseline()
        keep = "--keep" in sys.argv
        if not keep:
            try:
                run(compose("--profile", "crm", "--profile", "dashboard", "stop"), check=False, timeout=300)
                run(compose("--profile", "crm", "--profile", "dashboard", "rm", "-f"), check=False, timeout=300)
                run(compose("stop"), check=False, timeout=300)
                run(compose("rm", "-f"), check=False, timeout=300)
            except Exception:
                pass

    before_ops = sorted(v for v in before.get("volumes", []) if v in OPS_VOLUMES)
    after_ops = sorted(v for v in after.get("volumes", []) if v in OPS_VOLUMES)
    ops_preserved = before_ops == after_ops

    payload = {
        "phase": "9D",
        "kind": "linux_installation_qualification",
        "project": PROJECT,
        "mode": "quick" if quick else "full",
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "ok": ok and ops_preserved,
        "duration_s": time.time() - started,
        "steps": steps,
        "exact_commands": commands,
        "docker_system_df": docker_df_note(),
        "inference": {
            "ollama_started": False,
            "reference_model_pulled": False,
            "classification": "deferred_class_C_gpu_or_local_reference_hardware",
        },
        "operational_preservation": {
            "operational_volumes_unchanged": ops_preserved,
            "note": "CI may create nexus-ops-9d-ci-* volumes; operational nexus-ops-* volumes must remain unchanged.",
        },
        "resource_notes": {
            "runner_expectation": "GitHub-hosted ubuntu-latest public: 4 vCPU / 16 GB / 14 GB SSD; job timeout bound 6h; free unlimited for public standard runners",
            "model_pull_excluded": True,
            "gpu": "not available on standard GitHub-hosted runners; larger GPU runners are paid and out of scope",
        },
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"ok": payload["ok"], "duration_s": payload["duration_s"], "steps": len(steps), "mode": payload["mode"]}, indent=2))
    return 0 if payload["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
