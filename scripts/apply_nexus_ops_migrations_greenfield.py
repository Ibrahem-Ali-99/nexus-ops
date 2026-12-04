"""Apply ordered NEXUS OPS migrations to the Phase 9B greenfield project only."""
from __future__ import annotations

import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENV_FILE = os.environ.get("NEXUS_OPS_ENV_FILE", ".env.9b-greenfield")
COMPOSE_FILE = os.environ.get("NEXUS_OPS_COMPOSE_FILE", "compose.greenfield-9b.yaml")
PROJECT = os.environ.get("NEXUS_OPS_COMPOSE_PROJECT", "nexus-ops-9b-greenfield")
MIGRATION_DIR = ROOT / "database" / "migrations"


def load_env(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def compose_argv(*args: str) -> list[str]:
    sys.path.insert(0, str(ROOT / "scripts"))
    from docker_resource_guard import CI_COMPOSE_PROJECTS, ci_compose_argv, greenfield_compose_argv

    if PROJECT in CI_COMPOSE_PROJECTS:
        return ["docker", *ci_compose_argv(*args, env_file=ENV_FILE, compose_file=COMPOSE_FILE)]
    return ["docker", *greenfield_compose_argv(*args, env_file=ENV_FILE, compose_file=COMPOSE_FILE)]


def psql(sql: str, env: dict[str, str], *, file_stdin: bytes | None = None) -> str:
    database = env.get("NEXUS_OPS_DATABASE") or env.get("POSTGRES_DB") or "n8n"
    common = [
        "exec",
        "-T",
        "-e",
        f"POSTGRES_DB={database}",
        "-e",
        f"NEXUS_OPS_DB_ROLE={env['NEXUS_OPS_DB_ROLE']}",
        "-e",
        f"NEXUS_OPS_DB_PASSWORD={env['NEXUS_OPS_DB_PASSWORD']}",
        "postgres",
        "psql",
        "-v",
        "ON_ERROR_STOP=1",
        "-U",
        env["POSTGRES_USER"],
        "-d",
        database,
    ]
    if file_stdin is None:
        cmd = compose_argv(*common, "-Atq", "-c", sql)
        proc = subprocess.run(cmd, cwd=ROOT, capture_output=True, check=False)
    else:
        cmd = compose_argv(*common, "-f", "-")
        proc = subprocess.run(cmd, cwd=ROOT, input=file_stdin, capture_output=True, check=False)
    if proc.returncode != 0:
        raise SystemExit((proc.stderr or proc.stdout or b"psql failed").decode("utf-8", "replace"))
    return (proc.stdout or b"").decode("utf-8")


def main() -> int:
    env_path = ROOT / ENV_FILE
    if not env_path.is_file():
        raise SystemExit(f"{ENV_FILE} is required")
    env = load_env(env_path)
    for key in ("POSTGRES_USER", "NEXUS_OPS_DB_ROLE", "NEXUS_OPS_DB_PASSWORD"):
        if key not in env:
            raise SystemExit(f"{key} is required in {ENV_FILE}")

    psql(
        "DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname='nexus_ops') "
        "THEN EXECUTE 'CREATE SCHEMA nexus_ops'; END IF; END $$;",
        env,
    )
    exists = psql(
        "SELECT CASE WHEN to_regclass('nexus_ops.schema_migrations') IS NULL THEN 0 ELSE 1 END;",
        env,
    ).strip()
    if exists == "0":
        psql(
            "CREATE TABLE nexus_ops.schema_migrations ("
            "version INTEGER PRIMARY KEY,"
            "migration_name TEXT NOT NULL UNIQUE,"
            "checksum CHAR(64) NOT NULL CHECK (checksum ~ '^[0-9a-f]{64}$'),"
            "applied_mode TEXT NOT NULL CHECK (applied_mode IN ('applied','baseline')),"
            "applied_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,"
            "applied_by TEXT NOT NULL DEFAULT CURRENT_USER"
            ");",
            env,
        )

    up_to = int(os.environ.get("NEXUS_OPS_MIGRATIONS_UP_TO", "0"))
    files = sorted(MIGRATION_DIR.glob("*.sql"), key=lambda p: int(re.match(r"^(\d+)_", p.name).group(1)))
    applied = 0
    skipped = 0
    for path in files:
        match = re.match(r"^(\d+)_", path.name)
        version = int(match.group(1))
        if up_to and version > up_to:
            continue
        checksum = hashlib.sha256(path.read_bytes().replace(b"\r\n", b"\n").replace(b"\r", b"\n")).hexdigest()
        # Prefer LF normalization consistent with bash sed 's/\r$//'
        text = path.read_text(encoding="utf-8")
        checksum = hashlib.sha256(text.replace("\r\n", "\n").replace("\r", "\n").encode("utf-8")).hexdigest()
        tracked = psql(
            f"SELECT migration_name || '|' || checksum || '|' || applied_mode "
            f"FROM nexus_ops.schema_migrations WHERE version = {version};",
            env,
        ).strip()
        if tracked:
            name, tracked_checksum, mode = tracked.split("|", 2)
            if name != path.name or tracked_checksum != checksum:
                raise SystemExit(f"Migration ledger mismatch at {version}")
            print(f"skip {path.name} ({mode})")
            skipped += 1
            continue
        print(f"apply {path.name}")
        body = text.replace("\r\n", "\n").replace("\r", "\n").encode("utf-8")
        psql("", env, file_stdin=body)
        psql(
            "INSERT INTO nexus_ops.schema_migrations(version, migration_name, checksum, applied_mode) "
            f"VALUES ({version}, '{path.name}', '{checksum}', 'applied');",
            env,
        )
        applied += 1

    tip = psql("SELECT COALESCE(MAX(version),0) FROM nexus_ops.schema_migrations;", env).strip()
    print(f"greenfield migrations complete tip={tip} applied={applied} skipped={skipped} project={PROJECT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
