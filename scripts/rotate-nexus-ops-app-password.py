"""Rotate only the nexus_ops_app PostgreSQL login. Does not print secrets."""

from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPOSE = (
    "docker",
    "compose",
    "--project-name",
    "nexus-ops",
    "--env-file",
    str(ROOT / ".env"),
    "exec",
    "-T",
    "postgres",
)
IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
SECRET = re.compile(r"^[A-Za-z0-9_-]+$")


def run(label: str, args: tuple[str, ...], *, stdin: bytes | None = None, env: dict | None = None, check: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(
        args,
        cwd=ROOT,
        input=stdin,
        env=env or os.environ.copy(),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=60,
        check=False,
    )
    if check and result.returncode:
        sys.stderr.write(f"{label} failed.\n")
        sys.exit(1)
    return result


def require(name: str) -> str:
    value = os.environ.get(name, "")
    if not value:
        sys.stderr.write(f"Missing {name}.\n")
        sys.exit(1)
    return value


def grant_fingerprint() -> str:
    sql = b"""
SELECT md5(string_agg(routine_schema || '.' || specific_name, '|' ORDER BY 1))
  FROM information_schema.role_routine_grants
 WHERE grantee = 'nexus_ops_app';
"""
    result = run(
        "Grant fingerprint",
        (*COMPOSE, "sh", "-lc", 'psql -XAtq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'),
        stdin=sql,
    )
    return result.stdout.decode().strip()


def alter_password(role: str, password: str) -> None:
    if not IDENT.fullmatch(role) or not SECRET.fullmatch(password):
        sys.stderr.write("Refusing an unsafe PostgreSQL role or password shape.\n")
        sys.exit(1)
    sql = f"ALTER ROLE {role} PASSWORD '{password}';".encode()
    run(
        "ALTER ROLE",
        (*COMPOSE, "sh", "-lc", 'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'),
        stdin=sql,
    )


def login(user: str, password: str, database: str) -> bool:
    result = run(
        "TCP login probe",
        ("docker", "run", "--rm", "--network", "nexus-ops_default", "-e", "PGPASSWORD",
         "postgres:18.7-alpine", "psql", "-XAtq", "-h", "postgres", "-U", user, "-d", database, "-c", "SELECT current_user"),
        env={**os.environ, "PGPASSWORD": password},
        check=False,
    )
    if result.returncode != 0:
        return False
    return result.stdout.decode().strip() == user


def main() -> int:
    role = require("NEXUS_OPS_DB_ROLE")
    database = require("POSTGRES_DB")
    old_password = require("OLD_NEXUS_OPS_DB_PASSWORD")
    new_password = require("NEW_NEXUS_OPS_DB_PASSWORD")
    before = grant_fingerprint()
    alter_password(role, new_password)
    after = grant_fingerprint()
    if not before or before != after:
        sys.stderr.write("Routine grants for nexus_ops_app changed during password rotation.\n")
        return 1
    if login(role, old_password, database):
        sys.stderr.write("Previous nexus_ops_app password was still accepted over the Compose network.\n")
        return 1
    if not login(role, new_password, database):
        sys.stderr.write("Replacement nexus_ops_app password was rejected over the Compose network.\n")
        return 1
    sys.stderr.write("nexus_ops_app password rotated; routine grants unchanged; TCP login verified.\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
