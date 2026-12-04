"""Apply rotated PostgreSQL and MariaDB logins without printing secrets."""

from __future__ import annotations

import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPOSE = (
    "docker",
    "compose",
    "--project-name",
    "nexus-ops",
    "--env-file",
    str(ROOT / ".env"),
    "--profile",
    "dashboard",
    "--profile",
    "crm",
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
        timeout=90,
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


def postgres_alter(role: str, password: str) -> None:
    if not IDENT.fullmatch(role) or not SECRET.fullmatch(password):
        sys.stderr.write("Refusing an unsafe PostgreSQL role or password shape.\n")
        sys.exit(1)
    sql = f"ALTER ROLE {role} PASSWORD '{password}';".encode()
    run(
        f"PostgreSQL ALTER {role}",
        (*COMPOSE, "exec", "-T", "postgres", "sh", "-lc",
         'psql -Xq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'),
        stdin=sql,
    )


def postgres_login(user: str, password: str, database: str) -> bool:
    result = run(
        "PostgreSQL login probe",
        ("docker", "run", "--rm", "--network", "nexus-ops_default", "-e", "PGPASSWORD",
         "postgres:18.7-alpine", "psql", "-XAtq", "-h", "postgres", "-U", user, "-d", database, "-c", "SELECT 1"),
        env={**os.environ, "PGPASSWORD": password},
        check=False,
    )
    return result.returncode == 0


def maria_login(user: str, password: str) -> bool:
    result = run(
        "MariaDB login probe",
        ("docker", "run", "--rm", "--network", "nexus-ops-espocrm-internal", "-e", "MYSQL_PWD",
         "mariadb:11.8.10", "mariadb", "-h", "espocrm-db", "-u", user, "-N", "-e", "SELECT 1"),
        env={**os.environ, "MYSQL_PWD": password},
        check=False,
    )
    return result.returncode == 0


def maria_alter(root: str, app_user: str, app: str) -> None:
    if not IDENT.fullmatch(app_user) or not SECRET.fullmatch(root) or not SECRET.fullmatch(app):
        sys.stderr.write("Refusing an unsafe MariaDB identity or password shape.\n")
        sys.exit(1)
    sql = (
        f"ALTER USER 'root'@'%' IDENTIFIED BY '{root}';\n"
        f"ALTER USER 'root'@'localhost' IDENTIFIED BY '{root}';\n"
        f"ALTER USER '{app_user}'@'%' IDENTIFIED BY '{app}';\n"
        "FLUSH PRIVILEGES;\n"
    ).encode()
    current = os.environ.get("CURRENT_MARIADB_ROOT", "")
    if current and maria_login("root", current):
        result = run(
            "MariaDB ALTER",
            (*COMPOSE, "exec", "-T", "espocrm-db", "sh", "-lc", 'mariadb -uroot'),
            stdin=sql,
            env={**os.environ, "MYSQL_PWD": current},
            check=False,
        )
        if result.returncode == 0:
            return
    sys.stderr.write("MariaDB root login rejected; resetting passwords with a temporary offline grant table.\n")
    run("Stop MariaDB", (*COMPOSE, "stop", "espocrm-db"))
    run("Remove leftover recovery container", ("docker", "rm", "-f", "nexus-ops-mariadb-recover"), check=False)
    run(
        "Start MariaDB recovery",
        ("docker", "run", "-d", "--name", "nexus-ops-mariadb-recover", "--network", "none",
         "--volume", "nexus-ops-espocrm-db-data:/var/lib/mysql", "mariadb:11.8.10",
         "--skip-grant-tables", "--skip-networking"),
    )
    ready = False
    for _ in range(40):
        probe = run(
            "Recovery probe",
            ("docker", "exec", "nexus-ops-mariadb-recover", "mariadb", "-N", "-e", "SELECT 1"),
            check=False,
        )
        if probe.returncode == 0:
            ready = True
            break
        time.sleep(1)
    if not ready:
        sys.stderr.write("Temporary MariaDB recovery process did not accept local connections.\n")
        sys.exit(1)
    recover = b"FLUSH PRIVILEGES;\n" + sql
    run(
        "MariaDB recovery ALTER",
        ("docker", "exec", "-i", "nexus-ops-mariadb-recover", "mariadb"),
        stdin=recover,
    )
    run("Stop recovery", ("docker", "stop", "--time", "10", "nexus-ops-mariadb-recover"))
    run("Remove recovery", ("docker", "rm", "-f", "nexus-ops-mariadb-recover"), check=False)
    run("Start MariaDB", (*COMPOSE, "up", "-d", "--no-deps", "espocrm-db"))
    for _ in range(45):
        if run("MariaDB health", (*COMPOSE, "exec", "-T", "espocrm-db", "healthcheck.sh", "--connect", "--innodb_initialized"), check=False).returncode == 0:
            return
        time.sleep(2)
    sys.stderr.write("MariaDB did not become healthy after recovery.\n")
    sys.exit(1)


def main() -> int:
    admin = require("POSTGRES_USER")
    n8n_user = require("POSTGRES_NON_ROOT_USER")
    database = require("POSTGRES_DB")
    app_user = require("ESPOCRM_DB_USER")
    pg_admin = require("NEW_POSTGRES_PASSWORD")
    pg_n8n = require("NEW_POSTGRES_NON_ROOT_PASSWORD")
    maria_root = require("NEW_ESPOCRM_DB_ROOT_PASSWORD")
    maria_app = require("NEW_ESPOCRM_DB_PASSWORD")
    postgres_alter(admin, pg_admin)
    postgres_alter(n8n_user, pg_n8n)
    if not postgres_login(n8n_user, pg_n8n, database) or not postgres_login(admin, pg_admin, database):
        sys.stderr.write("Replacement PostgreSQL passwords were rejected over the Compose network.\n")
        return 1
    old_n8n = os.environ.get("OLD_POSTGRES_NON_ROOT_PASSWORD", "")
    old_admin = os.environ.get("OLD_POSTGRES_PASSWORD", "")
    if old_n8n and postgres_login(n8n_user, old_n8n, database):
        sys.stderr.write("Previous n8n database password was still accepted.\n")
        return 1
    if old_admin and postgres_login(admin, old_admin, database):
        sys.stderr.write("Previous PostgreSQL administrator password was still accepted.\n")
        return 1
    maria_alter(maria_root, app_user, maria_app)
    if not maria_login("root", maria_root) or not maria_login(app_user, maria_app):
        sys.stderr.write("Replacement MariaDB passwords were rejected over the CRM network.\n")
        return 1
    old_root = os.environ.get("OLD_ESPOCRM_DB_ROOT_PASSWORD", "")
    old_app = os.environ.get("OLD_ESPOCRM_DB_PASSWORD", "")
    if old_root and maria_login("root", old_root):
        sys.stderr.write("Previous MariaDB root password was still accepted.\n")
        return 1
    if old_app and maria_login(app_user, old_app):
        sys.stderr.write("Previous EspoCRM database password was still accepted.\n")
        return 1
    sys.stderr.write("Database logins were rotated and verified over Docker networks.\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
