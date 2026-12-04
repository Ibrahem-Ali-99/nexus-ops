"""Resume Phase 9B IQ against an already-running greenfield stack (no recreate)."""
from __future__ import annotations

import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from run_phase_9b_iq import (  # noqa: E402
    RESULTS,
    baseline,
    compose,
    cpu_feasibility,
    greenfield_invariants,
    http_ok,
    init_dashboard_local,
    migration_tip,
    native_smoke,
    pull_model,
    run,
    ts,
    wait_healthy,
)


def main() -> int:
    started = time.time()
    report_path = RESULTS / "phase-9b-installation-qualification.json"
    prior = {}
    if report_path.exists():
        try:
            prior = json.loads(report_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            prior = {}

    report = {
        "phase": "9B",
        "kind": "installation_qualification",
        "classification": "isolated_greenfield_verification",
        "independent_clean_host_qualification": False,
        "mode": "resume_existing_greenfield_stack",
        "started_at": ts(),
        "project": "nexus-ops-9b-greenfield",
        "git_head": run(["git", "rev-parse", "HEAD"], check=False).stdout.strip(),
        "prior_steps_retained": list((prior.get("steps") or {}).keys()),
        "steps": dict(prior.get("steps") or {}),
        "manual_steps": list(prior.get("manual_steps") or []) + ["Resumed against running greenfield containers"],
        "ok": False,
    }

    report["steps"]["baseline_before_resume"] = baseline(RESULTS / "phase-9b-operational-baseline-before.json")

    for service in ("postgres", "n8n", "ollama", "espocrm-db", "espocrm"):
        report["steps"][f"health_{service}"] = wait_healthy(service, 120)

    mig = run([sys.executable, "scripts/apply_nexus_ops_migrations_greenfield.py"], check=False, timeout=1800)
    report["steps"]["migrations"] = {
        "exit_code": mig.returncode,
        "stdout": mig.stdout,
        "stderr": mig.stderr,
        "tip": migration_tip() if mig.returncode == 0 else None,
    }

    report["steps"]["dashboard_init"] = init_dashboard_local()
    run(compose("--profile", "dashboard", "up", "-d", "--build", "dashboard"), check=False)
    report["steps"]["health_dashboard"] = wait_healthy("dashboard", 300)

    run([sys.executable, "scripts/bootstrap_n8n_workflows.py", "prepare"])
    run([sys.executable, "scripts/bootstrap_n8n_workflows.py", "owner-setup"])
    run([sys.executable, "scripts/bootstrap_n8n_workflows.py", "import"])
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

    before_vols = set(report["steps"]["baseline_before_resume"].get("volumes") or [])
    after_vols = set(report["steps"]["baseline_after"].get("volumes") or [])
    expected = {
        "nexus-ops-postgres-data",
        "nexus-ops-n8n-data",
        "nexus-ops-ollama-models",
        "nexus-ops-espocrm-db-data",
        "nexus-ops-espocrm-data",
        "nexus-ops-espocrm-custom",
        "nexus-ops-espocrm-custom-client",
    }
    report["operational_volumes_unchanged"] = before_vols == after_vols == expected
    report["duration_seconds"] = round(time.time() - started, 2)
    report["finished_at"] = ts()
    report["ok"] = all(
        [
            report["steps"]["migrations"].get("exit_code") == 0,
            report["steps"]["migrations"].get("tip") == "59",
            report["steps"]["workflow_verify"].get("ok") is True,
            report["steps"]["greenfield_invariants"].get("ok") is True,
            report["steps"]["http_n8n"].get("ok") is True,
            report["steps"]["http_dashboard"].get("ok") is True,
            report["operational_volumes_unchanged"] is True,
        ]
    )

    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    (RESULTS / "phase-9b-cpu-inference.json").write_text(
        json.dumps(report["steps"]["cpu_feasibility"], indent=2) + "\n", encoding="utf-8"
    )
    print(json.dumps({"ok": report["ok"], "duration_seconds": report["duration_seconds"], "tip": report["steps"]["migrations"].get("tip")}, indent=2))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:  # noqa: BLE001
        fail = {"phase": "9B", "ok": False, "error": str(exc), "finished_at": ts(), "mode": "resume"}
        RESULTS.mkdir(parents=True, exist_ok=True)
        (RESULTS / "phase-9b-installation-qualification.json").write_text(json.dumps(fail, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(fail, indent=2))
        raise
