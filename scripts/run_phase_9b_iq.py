"""Phase 9B isolated greenfield installation qualification runner.

Never touches operational nexus-ops volumes. Classifies evidence as isolated
greenfield verification, not independent clean-host qualification.
"""
from __future__ import annotations

import hashlib
import json
import os
import secrets
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENV_FILE = ".env.9b-greenfield"
COMPOSE_FILE = "compose.greenfield-9b.yaml"
PROJECT = "nexus-ops-9b-greenfield"
RESULTS = ROOT / "eval" / "results"
MODEL = os.environ.get("OLLAMA_MODEL", "qwen3:8b")
MODEL_DIGEST = "sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41"


def ts() -> str:
    return datetime.now(timezone.utc).isoformat()


def run(cmd: list[str], *, timeout: int | None = None, check: bool = True, input_text: str | None = None) -> subprocess.CompletedProcess:
    proc = subprocess.run(
        cmd,
        cwd=ROOT,
        input=input_text,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
        check=False,
    )
    if check and proc.returncode != 0:
        raise RuntimeError(
            f"Command failed ({proc.returncode}): {' '.join(cmd)}\n"
            f"stdout:\n{proc.stdout}\nstderr:\n{proc.stderr}"
        )
    return proc


def compose(*args: str) -> list[str]:
    sys.path.insert(0, str(ROOT / "scripts"))
    from docker_resource_guard import greenfield_compose_argv

    return ["docker", *greenfield_compose_argv(*args, env_file=ENV_FILE, compose_file=COMPOSE_FILE)]


def baseline(path: Path) -> dict:
    sys.path.insert(0, str(ROOT / "scripts"))
    from docker_resource_guard import capture_operational_baseline

    data = capture_operational_baseline()
    data["captured_at"] = ts()
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    return data


def wait_healthy(service: str, timeout_sec: int = 300) -> str:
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
            ["docker", "inspect", "--format", "{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}", cid],
            check=False,
        ).stdout.strip() or "unknown"
        last = status
        if status.lower() == "healthy" or (status.lower() == "running" and service in {"espocrm-daemon"}):
            return status
        time.sleep(5)
    raise TimeoutError(f"Service {service} not healthy within {timeout_sec}s (last={last})")


def init_dashboard_local() -> dict:
    local = ROOT / ".dashboard-local-9b"
    runtime = local / "runtime"
    runtime.mkdir(parents=True, exist_ok=True)
    operator_password = secrets.token_hex(24)
    database_password = secrets.token_hex(32)
    salt = secrets.token_bytes(16)
    # PBKDF2-HMAC-SHA256 600000 iterations matching init-dashboard.ps1
    import hashlib as _hashlib

    dk = _hashlib.pbkdf2_hmac("sha256", operator_password.encode(), salt, 600000, dklen=32)
    (local / "operator-password.txt").write_text(operator_password, encoding="utf-8")
    (runtime / "operator-verifier").write_text(f"{salt.hex()}:{dk.hex()}", encoding="utf-8")
    (runtime / "database-password").write_text(database_password, encoding="utf-8")
    admin = load_env_value("POSTGRES_USER", "nexus_admin")
    database = load_env_value("POSTGRES_DB", "n8n")
    sql = f"ALTER ROLE nexus_dashboard LOGIN PASSWORD '{database_password}';\n"
    run(
        compose("exec", "-T", "postgres", "psql", "-v", "ON_ERROR_STOP=1", "-U", admin, "-d", database, "-f", "-"),
        input_text=sql,
    )
    return {"operator_password_file": str(local / "operator-password.txt"), "runtime": str(runtime)}


def pull_model() -> dict:
    started = time.time()
    listing_before = run(compose("exec", "-T", "ollama", "ollama", "list"), check=False)
    pulled = False
    method = "already_present"
    if MODEL.split(":")[0] not in (listing_before.stdout or ""):
        run(compose("exec", "-T", "ollama", "ollama", "pull", MODEL), timeout=3600)
        pulled = True
        method = "ollama_pull"
    show = run(compose("exec", "-T", "ollama", "ollama", "show", MODEL, "--modelfile"), check=False)
    listing = run(compose("exec", "-T", "ollama", "ollama", "list"))
    return {
        "model": MODEL,
        "pulled": pulled,
        "method": method,
        "elapsed_seconds": round(time.time() - started, 2),
        "list": listing.stdout,
        "show_excerpt": (show.stdout or "")[:2000],
        "expected_digest": MODEL_DIGEST,
        "digest_id_observed": "500a1f067a9f" in (listing.stdout or ""),
    }


def native_smoke() -> dict:
    """Execute a minimal native n8n workflow smoke using CLI execute if available."""
    # Prefer document verification helper if imported (inactive is fine for CLI execute).
    workflow_id = "NxOpsPh7ADoc"
    proc = run(
        compose(
            "exec",
            "-T",
            "n8n",
            "n8n",
            "execute",
            f"--id={workflow_id}",
        ),
        check=False,
        timeout=180,
    )
    return {
        "workflow_id": workflow_id,
        "exit_code": proc.returncode,
        "stdout_tail": (proc.stdout or "")[-2000:],
        "stderr_tail": (proc.stderr or "")[-2000:],
        "ok": proc.returncode == 0,
        "method": "n8n execute CLI (native)",
    }


def greenfield_invariants() -> dict:
    admin = load_env_value("POSTGRES_USER", "nexus_admin")
    database = load_env_value("POSTGRES_DB", "n8n")
    sql = (ROOT / "tests" / "phase-9b-greenfield-invariants.sql").read_text(encoding="utf-8")
    proc = run(
        compose("exec", "-T", "postgres", "psql", "-v", "ON_ERROR_STOP=1", "-U", admin, "-d", database, "-f", "-"),
        input_text=sql,
        check=False,
    )
    return {
        "ok": proc.returncode == 0,
        "stdout": proc.stdout,
        "stderr": proc.stderr,
    }


def load_env_value(key: str, default: str = "") -> str:
    path = ROOT / ENV_FILE
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith(f"{key}="):
            return line.split("=", 1)[1].strip()
    return default


def migration_tip() -> str:
    admin = load_env_value("POSTGRES_USER", "nexus_admin")
    database = load_env_value("POSTGRES_DB", "n8n")
    proc = run(
        compose(
            "exec",
            "-T",
            "postgres",
            "psql",
            "-Atq",
            "-U",
            admin,
            "-d",
            database,
            "-c",
            "SELECT COALESCE(MAX(version),0) FROM nexus_ops.schema_migrations;",
        )
    )
    return proc.stdout.strip()


def http_ok(url: str) -> dict:
    try:
        import urllib.request

        with urllib.request.urlopen(url, timeout=10) as resp:
            body = resp.read(500).decode("utf-8", "replace")
            return {"url": url, "status": resp.status, "ok": 200 <= resp.status < 300, "body_excerpt": body}
    except Exception as exc:  # noqa: BLE001 - record failure in IQ report
        return {"url": url, "ok": False, "error": str(exc)}


def cpu_feasibility() -> dict:
    """Measure CPU inference with the same model using a disposable one-off container.

    Uses the greenfield ollama volume only. Does not modify operational ollama.
    """
    volume = "nexus-ops-9b-greenfield-ollama-models"
    image = "ollama/ollama@sha256:a61a8fd395dbb931cc8cb1b5da7a2510746575c87113fdc45b647ee59ef7f808"
    name = "nexus-ops-9b-greenfield-ollama-cpu-probe"
    # Ensure name is allowlisted-ish and temporary.
    run(["docker", "rm", "-f", name], check=False)
    started = time.time()
    run(
        [
            "docker",
            "run",
            "-d",
            "--name",
            name,
            "-e",
            "OLLAMA_HOST=0.0.0.0:11434",
            "-e",
            "OLLAMA_NUM_PARALLEL=1",
            "-e",
            "OLLAMA_NO_CLOUD=1",
            "-v",
            f"{volume}:/root/.ollama",
            image,
        ]
    )
    try:
        # Wait for API
        deadline = time.time() + 180
        while time.time() < deadline:
            probe = run(["docker", "exec", name, "ollama", "list"], check=False)
            if probe.returncode == 0:
                break
            time.sleep(3)
        def timed_generate(prompt: str, timeout_sec: int = 180) -> dict:
            t0 = time.time()
            try:
                proc = run(
                    ["docker", "exec", name, "ollama", "run", MODEL, prompt],
                    check=False,
                    timeout=timeout_sec,
                )
                return {
                    "seconds": round(time.time() - t0, 2),
                    "exit_code": proc.returncode,
                    "stdout_tail": (proc.stdout or "")[-500:],
                    "timed_out": False,
                }
            except subprocess.TimeoutExpired:
                return {
                    "seconds": timeout_sec,
                    "exit_code": -1,
                    "stdout_tail": "",
                    "timed_out": True,
                }

        first = timed_generate("Reply with exactly OK.")
        warm = timed_generate("Classify: invoice for office supplies. One word.")
        stats = run(["docker", "stats", name, "--no-stream", "--format", "{{.MemUsage}}\t{{.MemPerc}}"], check=False)
        practical = (
            not first["timed_out"]
            and not warm["timed_out"]
            and first["exit_code"] == 0
            and warm["exit_code"] == 0
            and warm["seconds"] < 120
        )
        return {
            "model": MODEL,
            "mode": "cpu_one_off_container",
            "total_probe_seconds": round(time.time() - started, 2),
            "first_generate": first,
            "warm_generate": warm,
            "docker_stats": stats.stdout.strip(),
            "practical": practical,
            "note": "Same qwen3:8b weights; no smaller model substitution. 180s generate timeout.",
        }
    finally:
        run(["docker", "rm", "-f", name], check=False)


def main() -> int:
    RESULTS.mkdir(parents=True, exist_ok=True)
    report: dict = {
        "phase": "9B",
        "kind": "installation_qualification",
        "classification": "isolated_greenfield_verification",
        "independent_clean_host_qualification": False,
        "started_at": ts(),
        "project": PROJECT,
        "compose_file": COMPOSE_FILE,
        "env_file": ENV_FILE,
        "git_head": run(["git", "rev-parse", "HEAD"], check=False).stdout.strip(),
        "steps": {},
        "manual_steps": [],
        "ok": False,
    }
    started = time.time()

    report["steps"]["baseline_before"] = baseline(RESULTS / "phase-9b-operational-baseline-before.json")
    report["steps"]["guard"] = json.loads(run([sys.executable, "scripts/docker_resource_guard.py", "assert-greenfield"]).stdout)

    if not (ROOT / ENV_FILE).exists():
        run([sys.executable, "scripts/init_secrets_greenfield.py"])
        report["manual_steps"].append("Generated .env.9b-greenfield via init_secrets_greenfield.py")
    else:
        report["manual_steps"].append("Reused existing .env.9b-greenfield")

    # Prepare sanitized workflows before mounting/import
    run([sys.executable, "scripts/bootstrap_n8n_workflows.py", "prepare"])
    report["steps"]["workflow_prepare"] = json.loads(
        (RESULTS / "phase-9b-workflow-bootstrap-prepare.json").read_text(encoding="utf-8")
    )

    report["steps"]["compose_config"] = {
        "ok": run(compose("config", "--quiet"), check=False).returncode == 0
    }

    # Ensure dashboard bind-mount path exists before first up (secrets filled after migrations).
    (ROOT / ".dashboard-local-9b" / "runtime").mkdir(parents=True, exist_ok=True)

    # Build/pull and start core + CRM first. Dashboard starts after DB role + secrets exist.
    report["manual_steps"].append("docker compose up -d --build for greenfield project only")
    up = run(
        compose(
            "--profile",
            "crm",
            "up",
            "-d",
            "--build",
        ),
        timeout=3600,
        check=False,
    )
    report["steps"]["compose_up"] = {
        "exit_code": up.returncode,
        "stderr_tail": (up.stderr or "")[-2000:],
        "stdout_tail": (up.stdout or "")[-2000:],
    }
    if up.returncode != 0:
        report["finished_at"] = ts()
        report["duration_seconds"] = round(time.time() - started, 2)
        (RESULTS / "phase-9b-installation-qualification.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        return 1

    for service in ("postgres", "n8n", "ollama", "espocrm-db", "espocrm"):
        report["steps"][f"health_{service}"] = wait_healthy(service, 600 if service != "ollama" else 300)

    # Migrations
    mig = run([sys.executable, "scripts/apply_nexus_ops_migrations_greenfield.py"], check=False, timeout=1800)
    report["steps"]["migrations"] = {
        "exit_code": mig.returncode,
        "stdout": mig.stdout,
        "stderr": mig.stderr,
        "tip": migration_tip() if mig.returncode == 0 else None,
    }

    # Dashboard secrets after migrations create nexus_dashboard
    report["steps"]["dashboard_init"] = init_dashboard_local()
    run(compose("--profile", "dashboard", "up", "-d", "--build", "dashboard"), check=False)
    report["steps"]["health_dashboard"] = wait_healthy("dashboard", 300)

    # Owner + workflow import
    run([sys.executable, "scripts/bootstrap_n8n_workflows.py", "owner-setup"])
    run([sys.executable, "scripts/bootstrap_n8n_workflows.py", "import"])
    # Idempotent second import
    run([sys.executable, "scripts/bootstrap_n8n_workflows.py", "import"])
    verify = run([sys.executable, "scripts/bootstrap_n8n_workflows.py", "verify"], check=False)
    report["steps"]["workflow_verify"] = json.loads(
        (RESULTS / "phase-9b-workflow-bootstrap-verify.json").read_text(encoding="utf-8")
    )
    report["steps"]["workflow_verify"]["verify_exit"] = verify.returncode

    report["steps"]["model"] = pull_model()
    report["steps"]["greenfield_invariants"] = greenfield_invariants()
    report["steps"]["http_n8n"] = http_ok("http://127.0.0.1:5779/healthz")
    report["steps"]["http_dashboard"] = http_ok("http://127.0.0.1:5790/healthz")
    report["steps"]["http_espocrm"] = http_ok("http://127.0.0.1:5780/")
    report["steps"]["native_smoke"] = native_smoke()
    report["steps"]["cpu_feasibility"] = cpu_feasibility()

    report["steps"]["baseline_after"] = baseline(RESULTS / "phase-9b-operational-baseline-after.json")
    before_vols = set(report["steps"]["baseline_before"].get("volumes") or [])
    after_vols = set(report["steps"]["baseline_after"].get("volumes") or [])
    report["operational_volumes_unchanged"] = before_vols == after_vols == {
        "nexus-ops-postgres-data",
        "nexus-ops-n8n-data",
        "nexus-ops-ollama-models",
        "nexus-ops-espocrm-db-data",
        "nexus-ops-espocrm-data",
        "nexus-ops-espocrm-custom",
        "nexus-ops-espocrm-custom-client",
    }

    report["duration_seconds"] = round(time.time() - started, 2)
    report["finished_at"] = ts()
    report["ok"] = all(
        [
            report["steps"]["compose_up"]["exit_code"] == 0,
            report["steps"]["migrations"].get("exit_code") == 0,
            report["steps"]["migrations"].get("tip") == "59",
            report["steps"]["workflow_verify"].get("ok") is True,
            report["steps"]["greenfield_invariants"].get("ok") is True,
            report["steps"]["http_n8n"].get("ok") is True,
            report["steps"]["http_dashboard"].get("ok") is True,
            report["operational_volumes_unchanged"] is True,
            report["independent_clean_host_qualification"] is False,
        ]
    )
    (RESULTS / "phase-9b-installation-qualification.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    (RESULTS / "phase-9b-cpu-inference.json").write_text(
        json.dumps(report["steps"]["cpu_feasibility"], indent=2) + "\n", encoding="utf-8"
    )
    print(json.dumps({"ok": report["ok"], "duration_seconds": report["duration_seconds"], "tip": report["steps"]["migrations"].get("tip")}, indent=2))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:  # noqa: BLE001
        fail = {
            "phase": "9B",
            "ok": False,
            "error": str(exc),
            "finished_at": ts(),
            "classification": "isolated_greenfield_verification",
            "independent_clean_host_qualification": False,
        }
        RESULTS.mkdir(parents=True, exist_ok=True)
        (RESULTS / "phase-9b-installation-qualification.json").write_text(json.dumps(fail, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(fail, indent=2))
        raise
