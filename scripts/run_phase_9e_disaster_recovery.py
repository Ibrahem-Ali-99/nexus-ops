#!/usr/bin/env python3
"""Greenfield backup + restore into disposable DR resources (never over ops/greenfield volumes).

Reproducible:
  py -3 scripts/run_phase_9e_disaster_recovery.py
"""
from __future__ import annotations

import secrets
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from docker_resource_guard import (  # noqa: E402
    assert_safe_container_remove,
    assert_safe_volume_remove,
)
from phase_9e_common import (  # noqa: E402
    DR_FULL_RESTORE_MIN_FREE_GIB,
    RESULTS,
    compose,
    guard_preflight,
    host_memory_gib,
    load_env,
    run,
    utc_now,
    write_html,
    write_json,
    write_junit,
)

OUT_JSON = RESULTS / "phase-9e-disaster-recovery.json"
OUT_JUNIT = RESULTS / "phase-9e-disaster-recovery-junit.xml"
OUT_HTML = RESULTS / "phase-9e-disaster-recovery-report.html"
BASELINE_BEFORE = RESULTS / "phase-9e-ops-baseline-dr-before.json"
BASELINE_AFTER = RESULTS / "phase-9e-ops-baseline-dr-after.json"
STORE = ROOT / ".release-backups" / "phase-9e"


def record(steps: list[dict[str, Any]], name: str, ok: bool, detail: str = "", duration_s: float = 0.0) -> None:
    steps.append(
        {
            "id": name,
            "status": "pass" if ok else "fail",
            "ok": ok,
            "detail": detail[:1500],
            "duration_s": duration_s,
        }
    )
    print(f"[{'PASS' if ok else 'FAIL'}] {name}", flush=True)


def main() -> int:
    pre = guard_preflight()
    write_json(BASELINE_BEFORE, pre["operational_baseline"])
    started = time.time()
    steps: list[dict[str, Any]] = []
    token = secrets.token_hex(4)
    volume = f"nexus-ops-dr-9e-{token}-pg"
    container = f"nexus-ops-dr-9e-{token}-pg"
    dump = STORE / f"greenfield-{token}.dump"
    mem = host_memory_gib()

    # Postgres-only disposable restore needs far less than a full CRM+dashboard drill.
    pg_only_floor = 1.5
    if mem["free_gib"] < pg_only_floor:
        record(
            steps,
            "host_memory_gate",
            False,
            detail=(
                f"free_gib={mem['free_gib']:.2f} < {pg_only_floor} "
                f"(full-stack floor remains {DR_FULL_RESTORE_MIN_FREE_GIB})"
            ),
        )
        summary = {
            "phase": "9E",
            "kind": "disaster_recovery",
            "ok": False,
            "aborted_before_start": True,
            "host_memory": mem,
            "finished_at": utc_now(),
        }
        write_json(OUT_JSON, {"summary": summary, "cases": steps})
        return 2
    record(
        steps,
        "host_memory_gate",
        True,
        detail=f"free_gib={mem['free_gib']:.2f}; pg_only_floor={pg_only_floor}; full_stack_floor={DR_FULL_RESTORE_MIN_FREE_GIB}",
    )

    try:
        STORE.mkdir(parents=True, exist_ok=True)
        env = load_env()

        t0 = time.time()
        with dump.open("wb") as out:
            proc = subprocess.run(
                compose(
                    "exec",
                    "-T",
                    "postgres",
                    "sh",
                    "-ec",
                    'exec pg_dump -Fc --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"',
                ),
                cwd=ROOT,
                stdout=out,
                stderr=subprocess.PIPE,
                timeout=600,
            )
        if proc.returncode != 0:
            raise RuntimeError((proc.stderr or b"").decode(errors="replace")[-1500:])
        record(
            steps,
            "greenfield_postgres_backup",
            True,
            detail=f"bytes={dump.stat().st_size}",
            duration_s=time.time() - t0,
        )

        t0 = time.time()
        assert_safe_volume_remove(volume, dry_run=True)
        run(["docker", "volume", "create", volume])
        record(steps, "disposable_volume_created", True, detail=volume, duration_s=time.time() - t0)

        t0 = time.time()
        assert_safe_container_remove(container, dry_run=True)
        db_user = env.get("POSTGRES_USER", "nexus_admin")
        db_name = env.get("POSTGRES_DB", "n8n")
        run(
            [
                "docker",
                "run",
                "-d",
                "--pull",
                "never",
                "--name",
                container,
                "-e",
                "POSTGRES_PASSWORD=phase9e-dr-temp",
                "-e",
                f"POSTGRES_USER={db_user}",
                "-e",
                f"POSTGRES_DB={db_name}",
                "--memory",
                "512m",
                # Postgres 18+ expects the volume at /var/lib/postgresql (not .../data).
                "-v",
                f"{volume}:/var/lib/postgresql",
                "postgres:18.7-alpine",
            ]
        )
        ready = False
        last_probe = ""
        for _ in range(90):
            state = run(
                ["docker", "inspect", "-f", "{{.State.Status}}|{{.State.ExitCode}}|{{.State.Error}}", container],
                check=False,
                timeout=15,
            )
            status_line = (state.stdout or "").strip()
            if status_line.startswith("exited") or status_line.startswith("dead"):
                logs = run(["docker", "logs", "--tail", "80", container], check=False, timeout=30)
                raise RuntimeError(
                    f"disposable postgres exited: {status_line}\n{(logs.stdout or '')[-1500:]}\n{(logs.stderr or '')[-500:]}"
                )
            probe = run(
                ["docker", "exec", container, "pg_isready", "-U", db_user, "-d", db_name],
                check=False,
                timeout=30,
            )
            last_probe = (probe.stdout or probe.stderr or "").strip()
            if probe.returncode == 0:
                ready = True
                break
            time.sleep(2)
        if not ready:
            logs = run(["docker", "logs", "--tail", "80", container], check=False, timeout=30)
            raise RuntimeError(
                f"disposable postgres not ready after wait; last={last_probe!r}\n{(logs.stdout or '')[-1500:]}"
            )
        record(steps, "disposable_postgres_ready", True, detail=container, duration_s=time.time() - t0)

        t0 = time.time()
        run(["docker", "cp", str(dump), f"{container}:/tmp/greenfield.dump"])
        restore = run(
            [
                "docker",
                "exec",
                container,
                "pg_restore",
                "-U",
                db_user,
                "-d",
                db_name,
                "--clean",
                "--if-exists",
                "/tmp/greenfield.dump",
            ],
            check=False,
            timeout=900,
        )
        count = run(
            [
                "docker",
                "exec",
                container,
                "psql",
                "-U",
                db_user,
                "-d",
                db_name,
                "-Atc",
                "SELECT count(*) FROM information_schema.tables WHERE table_schema='nexus_ops';",
            ],
            check=False,
            timeout=60,
        )
        tables = int((count.stdout or "0").strip() or "0")
        mig = run(
            [
                "docker",
                "exec",
                container,
                "psql",
                "-U",
                db_user,
                "-d",
                db_name,
                "-Atc",
                "SELECT count(*), coalesce(max(version),0) FROM nexus_ops.schema_migrations;",
            ],
            check=False,
            timeout=60,
        )
        record(
            steps,
            "restore_integrity_nexus_ops_tables",
            tables > 0 and count.returncode == 0,
            detail=f"nexus_ops_tables={tables} migrations={ (mig.stdout or '').strip() } pg_restore_code={restore.returncode}",
            duration_s=time.time() - t0,
        )

        t0 = time.time()
        has_key = "N8N_ENCRYPTION_KEY=" in (ROOT / ".env.9b-greenfield").read_text(encoding="utf-8")
        record(
            steps,
            "isolated_credentials_key_preserved_on_source",
            has_key,
            detail="Source greenfield encryption key retained; DR container uses disposable password only.",
            duration_s=time.time() - t0,
        )

        t0 = time.time()
        inspect = run(["docker", "inspect", "-f", "{{range .Mounts}}{{.Name}} {{end}}", container], check=False)
        mounts = (inspect.stdout or "").strip()
        unsafe = any(name in mounts for name in ("nexus-ops-postgres-data", "nexus-ops-n8n-data", "nexus-ops-9b-greenfield"))
        record(
            steps,
            "restore_not_on_operational_or_greenfield_volumes",
            (not unsafe) and volume in mounts,
            detail=mounts,
            duration_s=time.time() - t0,
        )
    except Exception as exc:  # noqa: BLE001
        record(steps, "fatal", False, detail=str(exc))
    finally:
        run(["docker", "rm", "-f", container], check=False, timeout=60)
        run(["docker", "volume", "rm", "-f", volume], check=False, timeout=60)

    post = guard_preflight()
    write_json(BASELINE_AFTER, post["operational_baseline"])
    ops_preserved = pre["operational_baseline"].get("volumes") == post["operational_baseline"].get("volumes")
    cases = [{"id": s["id"], "status": s["status"], "detail": s["detail"], "duration_s": s["duration_s"]} for s in steps]
    cases.append(
        {
            "id": "ops_volumes_preserved",
            "status": "pass" if ops_preserved else "fail",
            "detail": "operational volumes compared before/after",
            "duration_s": 0.0,
        }
    )
    ok = all(c["status"] == "pass" for c in cases)
    measured = next((s["duration_s"] for s in steps if s["id"] == "restore_integrity_nexus_ops_tables"), None)
    summary = {
        "phase": "9E",
        "kind": "disaster_recovery",
        "ok": ok,
        "duration_s": round(time.time() - started, 2),
        "measured_restore_s": measured,
        "measured_recovery_path": "greenfield pg_dump -> disposable postgres:18 volume restore",
        "rto_rpo_claims": "none — measured restore duration only; no unsupported guarantees",
        "artifacts": {"dump": str(dump.relative_to(ROOT)) if dump.exists() else None},
        "limitations": [
            "EspoCRM file/SQL restore drill not repeated in this runner (postgres integrity primary).",
            "Post-restore native n8n execution against disposable-only DB not wired (requires full stack).",
            "Dashboard availability verified on greenfield separately, not on disposable-only DB.",
        ],
        "finished_at": utc_now(),
    }
    write_json(OUT_JSON, {"summary": summary, "cases": cases, "steps": steps, "preflight": pre})
    write_junit(OUT_JUNIT, "phase-9e-disaster-recovery", cases)
    write_html(OUT_HTML, "Phase 9E Disaster Recovery", summary, cases)
    print(__import__("json").dumps(summary, indent=2))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
