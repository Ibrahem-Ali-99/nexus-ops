"""Incident R2: validate backup bundle and rehearse disposable restore + forward migrations."""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import re
import subprocess
import sys
from datetime import UTC, datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "eval" / "results" / "incident-r2-rehearsal.json"
MIGRATIONS = (57, 58, 59)


def load_release_backup():
    path = ROOT / "scripts" / "release-backup.py"
    spec = importlib.util.spec_from_file_location("release_backup", path)
    mod = importlib.util.module_from_spec(spec)
    assert spec.loader
    spec.loader.exec_module(mod)
    return mod


def sha256_file(path: Path) -> str:
    return hashlib.file_digest(path.open("rb"), "sha256").hexdigest()


def validate_all_manifests(store: Path) -> list[dict]:
    rb = load_release_backup()
    results = []
    for manifest in sorted(store.glob("*/manifest.json")):
        bid = manifest.parent.name
        try:
            rb.checked_backup(bid)
            ok = True
            err = None
        except Exception as exc:  # noqa: BLE001 — report all validation failures
            ok = False
            err = type(exc).__name__
        results.append({"backup_id": bid, "manifest_ok": ok, "error": err})
    return results


def dump_inventory(dump_path: Path) -> dict:
    listing = subprocess.run(
        ["docker", "run", "--rm", "-v", f"{dump_path.as_posix()}:/dump:ro", "postgres:18.7-alpine", "pg_restore", "-l", "/dump"],
        capture_output=True,
        text=True,
        timeout=120,
        check=True,
    ).stdout
    patterns = {
        "workflow_entity": "TABLE DATA public workflow_entity",
        "credentials_entity": "TABLE DATA public credentials_entity",
        "execution_entity": "TABLE DATA public execution_entity",
        "workflow_history": "TABLE DATA public workflow_history",
        "schema_migrations": "TABLE DATA nexus_ops schema_migrations",
        "sales_crm_sync_queue": "TABLE DATA nexus_ops sales_crm_sync_queue",
        "notification_outbox": "TABLE DATA nexus_ops notification_outbox",
        "invoices": "TABLE DATA nexus_ops invoices",
        "approval_requests": "TABLE DATA nexus_ops approval_requests",
    }
    found = {key: key.replace("_", " ") in listing or patterns[key].split()[-2] in listing for key in patterns}
    for key, needle in patterns.items():
        found[key] = needle.replace("TABLE DATA ", "") in listing or any(
            part in listing for part in needle.split()[2:]
        )
    return {"toc_lines": len(listing.splitlines()), "sections_present": found}


def dotenv_keys(path: Path) -> dict[str, bool]:
    keys = {}
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        m = re.fullmatch(r"([A-Z][A-Z0-9_]*)=(.*)", line.strip())
        if m:
            keys[m.group(1)] = bool(m.group(2).strip())
    return keys


def psql_lines(rb, container: str, admin: str, database: str, sql: str) -> list[str]:
    out = rb.docker(
        "R2 SQL",
        "exec",
        container,
        "psql",
        "-XAt",
        "-F",
        "|",
        "-v",
        "ON_ERROR_STOP=1",
        "-U",
        admin,
        "-d",
        database,
        "-c",
        sql,
    ).stdout.decode().strip().splitlines()
    return out


def migration_checksum(path: Path) -> str:
    raw = path.read_text(encoding="utf-8").replace("\r\n", "\n").replace("\r", "\n")
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def apply_forward_migrations(rb, container: str, admin: str, database: str, app_role: str, app_password: str) -> list[dict]:
    applied = []
    for version in MIGRATIONS:
        matches = list((ROOT / "database" / "migrations").glob(f"{version:03d}_*.sql"))
        if len(matches) != 1:
            raise RuntimeError(f"Expected one migration file for {version}")
        mig = matches[0]
        checksum = migration_checksum(mig)
        sql = mig.read_text(encoding="utf-8")
        mig_env = os.environ | {
            "NEXUS_OPS_DB_ROLE": app_role,
            "NEXUS_OPS_DB_PASSWORD": app_password,
        }
        proc = subprocess.run(
            ["docker", "exec", "-i", "-e", "NEXUS_OPS_DB_ROLE", "-e", "NEXUS_OPS_DB_PASSWORD", container,
             "psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-U", admin, "-d", database],
            input=sql.encode(),
            capture_output=True,
            timeout=180,
            check=False,
            env=mig_env,
        )
        if proc.returncode:
            raise RuntimeError(f"Migration {version} failed")
        row = psql_lines(
            rb,
            container,
            admin,
            database,
            f"SELECT version, checksum, applied_mode FROM nexus_ops.schema_migrations WHERE version={version};",
        )
        applied.append({"version": version, "file": mig.name, "expected_checksum": checksum, "ledger_row": row[0] if row else None})
    return applied


def try_decrypt_credentials(rb, container: str, database: str, user: str, password: str, encryption_key: str) -> dict:
    env = os.environ | {
        "DB_TYPE": "postgresdb",
        "DB_POSTGRESDB_HOST": "postgres",
        "DB_POSTGRESDB_DATABASE": database,
        "DB_POSTGRESDB_USER": user,
        "DB_POSTGRESDB_PASSWORD": password,
        "N8N_ENCRYPTION_KEY": encryption_key,
        "N8N_DIAGNOSTICS_ENABLED": "false",
        "N8N_VERSION_NOTIFICATIONS_ENABLED": "false",
    }
    # Ephemeral network attach: run n8n CLI on same docker network as pg container (alias postgres).
    net = rb.docker("Inspect PG network", "inspect", container, "--format", "{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}").stdout.decode().strip()
    n8n = rb.docker(
        "Credential decrypt count",
        "run",
        "--pull",
        "never",
        "--rm",
        "--network",
        net,
        *[a for k in ("DB_TYPE", "DB_POSTGRESDB_HOST", "DB_POSTGRESDB_DATABASE", "DB_POSTGRESDB_USER",
                      "DB_POSTGRESDB_PASSWORD", "N8N_ENCRYPTION_KEY", "N8N_DIAGNOSTICS_ENABLED",
                      "N8N_VERSION_NOTIFICATIONS_ENABLED") for a in ("-e", k)],
        "nexus-ops-n8n:2.49.8-ocr",
        "export:credentials",
        "--all",
        "--decrypted",
        "--output=/dev/null",
        env=env,
        timeout=120,
        allow_failure=True,
    )
    m = re.search(rb"Successfully exported ([0-9]+) credential", n8n.stdout + n8n.stderr)
    return {"decrypted_count": int(m.group(1)) if m else 0, "exit_code": n8n.returncode}


def workflow_export_ids() -> set[str]:
    ids = set()
    for path in (ROOT / "workflows").glob("*.export.json"):
        data = json.loads(path.read_text(encoding="utf-8"))
        wid = data.get("id") or data.get("workflowId")
        if wid:
            ids.add(str(wid))
    return ids


def rehearse(backup_id: str) -> dict:
    rb = load_release_backup()
    sys.path.insert(0, str(ROOT / "scripts"))
    from docker_resource_guard import assert_not_forbidden_compose_argv  # noqa: WPS433

    assert_not_forbidden_compose_argv(["compose", "rm", "-fv", "espocrm-7b3e"])
    directory = rb.checked_backup(backup_id)
    backup_config = rb.dotenv(directory / "environment")
    current_keys = dotenv_keys(ROOT / ".env")
    current_key = (ROOT / ".env").read_text(encoding="utf-8-sig")
    m = re.search(r"^N8N_ENCRYPTION_KEY=(.*)$", current_key, re.M)
    current_n8n_key = m.group(1).strip().strip('"').strip("'") if m else ""

    report = {
        "phase": "incident-r2",
        "backup_id": backup_id,
        "started_utc": datetime.now(UTC).isoformat(),
        "manifest_validation_all": validate_all_manifests(rb.STORE),
        "dump_inventory": dump_inventory(directory / "postgres.dump"),
        "backup_environment_keys_present": {k: backup_config.get(k) is not None for k in (
            "POSTGRES_DB", "N8N_ENCRYPTION_KEY", "POSTGRES_NON_ROOT_USER")},
        "current_env_keys_present": {k: current_keys.get(k, False) for k in ("N8N_ENCRYPTION_KEY", "POSTGRES_NON_ROOT_PASSWORD", "NEXUS_OPS_DB_PASSWORD")},
    }

    # Full disposable proof (release verify) — isolated prefix nexus-ops-dr-*
    proof_json = subprocess.run(
        [sys.executable, str(ROOT / "scripts" / "release-backup.py"), "verify", "--backup-id", backup_id],
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=600,
        check=False,
    )
    report["release_verify"] = {
        "exit_code": proof_json.returncode,
        "stdout_tail": proof_json.stdout.strip().splitlines()[-1] if proof_json.stdout else None,
        "stderr_tail": (proof_json.stderr or "").strip().splitlines()[-3:] if proof_json.stderr else None,
    }
    if proof_json.returncode != 0:
        report["status"] = "verify_failed"
        OUT.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        return report

    verify_proof = json.loads(proof_json.stdout.strip().splitlines()[-1])
    report["disposable_verify_proof"] = verify_proof

    # Second disposable pass: restore + forward migrations + invariants (does not touch operational compose).
    import secrets
    import gzip
    import shutil
    from contextlib import ExitStack

    prefix = rb.PREFIX + secrets.token_hex(6)
    pg = prefix + "-pg"
    net = prefix + "-net"
    pgun = "restore_" + secrets.token_hex(5)
    pgdb = backup_config["POSTGRES_DB"]
    isolated = os.environ | {"POSTGRES_PASSWORD": secrets.token_urlsafe(32)}
    with ExitStack() as clean:
        subnet = f"198.19.{secrets.randbelow(256)}.{16 * secrets.randbelow(16)}/28"
        rb.docker("R2 network", "network", "create", "--internal", "--subnet", subnet, net, allow_failure=True)
        clean.callback(rb.cleanup, "network", net)
        rb.docker("R2 PostgreSQL", "run", "--pull", "never", "-d", "--name", pg, "--network", net, "--network-alias", "postgres",
                  "-e", "POSTGRES_PASSWORD", "-e", f"POSTGRES_USER={pgun}", "-e", f"POSTGRES_DB={pgdb}", "postgres:18.7-alpine", env=isolated)
        clean.callback(rb.cleanup, "container", pg)
        rb.bounded_ready("R2 PG ready", ("exec", pg, "pg_isready", "-h", "127.0.0.1", "-U", pgun, "-d", pgdb))
        with (directory / "postgres-roles.sql").open("rb") as src:
            rb.docker("R2 roles", "exec", "-i", pg, "psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-U", pgun, "-d", pgdb, stdin=src)
        with (directory / "postgres.dump").open("rb") as src:
            rb.docker("R2 pg_restore", "exec", "-i", pg, "pg_restore", "--single-transaction", "--exit-on-error",
                      "-U", pgun, "-d", pgdb, stdin=src, timeout=600)

        snap_sql = """
            SELECT 'pending_hist', count(*)::text, md5(coalesce(string_agg(to_jsonb(q)::text,'|' ORDER BY crm_sync_id),''))
              FROM nexus_ops.sales_crm_sync_queue q WHERE crm_sync_id<=64 AND sync_status='pending';
            SELECT 'floors', live_enabled::text, email_floor::text, crm_floor::text FROM nexus_ops.phase5d_orchestration_policy LIMIT 1;
            SELECT 'workflows', count(*)::text FROM public.workflow_entity;
            SELECT 'credentials', count(*)::text FROM public.credentials_entity;
            SELECT 'executions', count(*)::text FROM public.execution_entity;
            SELECT 'workflow_history', count(*)::text FROM public.workflow_history;
            SELECT 'invoices', count(*)::text FROM nexus_ops.invoices;
            SELECT 'approvals', count(*)::text FROM nexus_ops.approval_requests;
            SELECT 'outbox', count(*)::text FROM nexus_ops.notification_outbox;
            SELECT 'migrations', max(version)::text FROM nexus_ops.schema_migrations;
        """
        pre = {}
        for line in psql_lines(rb, pg, pgun, pgdb, snap_sql):
            pre[line.split("|", 1)[0]] = line

        report["pre_migration_counts"] = pre
        pending_parts = pre.get("pending_hist", "").split("|")
        floor_parts = pre.get("floors", "").split("|")
        report["pre_migration_invariants"] = {
            "pending_count": int(pending_parts[1]) if len(pending_parts) > 1 and pending_parts[1].isdigit() else None,
            "digest": pending_parts[2] if len(pending_parts) > 2 else None,
            "floors_email": int(floor_parts[2]) if len(floor_parts) > 2 and floor_parts[2].isdigit() else None,
            "floors_crm": int(floor_parts[3]) if len(floor_parts) > 3 and floor_parts[3].isdigit() else None,
            "live_gate_closed": len(floor_parts) > 1 and floor_parts[1] == "f",
        }

        rb.restore_password(pg, pgun, pgdb, backup_config["POSTGRES_NON_ROOT_USER"], backup_config["POSTGRES_NON_ROOT_PASSWORD"])
        cred_backup = try_decrypt_credentials(
            rb, pg, pgdb, backup_config["POSTGRES_NON_ROOT_USER"], backup_config["POSTGRES_NON_ROOT_PASSWORD"],
            backup_config["N8N_ENCRYPTION_KEY"],
        )
        cred_current = try_decrypt_credentials(
            rb, pg, pgdb, backup_config["POSTGRES_NON_ROOT_USER"], backup_config["POSTGRES_NON_ROOT_PASSWORD"],
            current_n8n_key,
        ) if current_n8n_key else {"skipped": True}
        report["credential_decrypt"] = {
            "using_backup_environment_key": cred_backup,
            "using_current_dotenv_key": cred_current,
            "reconciliation_note": "If counts differ, preserve current N8N_ENCRYPTION_KEY for operational restore; reconcile rotated DB passwords via postgres-roles + .env after restore.",
        }

        wf_ids = psql_lines(rb, pg, pgun, pgdb, "SELECT id FROM public.workflow_entity ORDER BY id;")
        exports = workflow_export_ids()
        report["workflow_recovery"] = {
            "native_workflow_ids_in_backup": wf_ids,
            "export_ids_in_repo": sorted(exports),
            "missing_in_backup": sorted(exports - set(wf_ids)),
            "extra_in_backup_not_in_exports": sorted(set(wf_ids) - exports),
        }

        applied = apply_forward_migrations(
            rb,
            pg,
            pgun,
            pgdb,
            backup_config.get("NEXUS_OPS_DB_ROLE") or "nexus_ops_app",
            backup_config.get("NEXUS_OPS_DB_PASSWORD") or backup_config["POSTGRES_NON_ROOT_PASSWORD"],
        )
        report["forward_migrations_057_059"] = applied

        inv = (ROOT / "tests" / "phase-7a-invariants.sql").read_text(encoding="utf-8")
        inv_proc = subprocess.run(
            ["docker", "exec", "-i", pg, "psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-U", pgun, "-d", pgdb],
            input=inv.encode(),
            capture_output=True,
            timeout=60,
            check=False,
        )
        report["phase_7a_invariants_after_forward_migrations"] = {
            "exit_code": inv_proc.returncode,
            "stderr_redacted": inv_proc.stderr.decode(errors="replace")[-500:] if inv_proc.returncode else None,
        }

    # Operational EspoCRM read-only cross-check (no mutations).
    espo = subprocess.run(
        ["docker", "compose", "exec", "-T", "espocrm-db", "sh", "-ec",
         'MYSQL_PWD="$MARIADB_PASSWORD" mariadb -N -u"$MARIADB_USER" "$MARIADB_DATABASE" -e "SELECT COUNT(*) FROM account;"'],
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    report["operational_espocrm_preserved"] = {
        "account_count_sample": espo.stdout.strip() if espo.returncode == 0 else None,
        "note": "PostgreSQL CRM sync queue restored in disposable; compare queue remote IDs to operational EspoCRM during operational restore planning.",
    }

    report["ollama_recovery"] = {
        "required_digest": "sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41",
        "model_name": "qwen3:8b",
        "pull_command": "docker compose exec -T ollama ollama pull qwen3:8b@sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41",
        "verify_command": "docker compose exec -T ollama ollama show qwen3:8b --verbose",
        "note": "Model cache not in release backup; operational volume currently empty.",
    }

    report["status"] = "rehearsal_complete" if inv_proc.returncode == 0 else "invariants_failed_post_migrate"
    report["finished_utc"] = datetime.now(UTC).isoformat()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"report": str(OUT), "status": report["status"]}))
    return report


def main() -> int:
    backup_id = sys.argv[1] if len(sys.argv) > 1 else "20261203T130758Z-15fee7cc"
    try:
        rehearse(backup_id)
    except Exception as exc:  # noqa: BLE001
        print(f"R2 rehearsal failed: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())