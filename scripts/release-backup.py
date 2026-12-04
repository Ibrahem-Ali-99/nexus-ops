"""Create a protected NEXUS OPS backup and prove restore in disposable Docker resources."""

import argparse
import csv
import gzip
import hashlib
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tarfile
import time
from contextlib import ExitStack
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from pathlib import Path, PurePosixPath
from threading import Barrier


ROOT = Path(__file__).resolve().parents[1]
STORE = ROOT / ".release-backups"
PREFIX = "nexus-ops-dr-"
CRM_ROOTS = ("data", "custom", "client/custom")
CRM_IMAGE = "nexus-ops-espocrm:10.0.11-phase7a"
RUNTIME = ("database-password", "operator-verifier", "action-database-password", "action-verifier")
COMPOSE = ("docker", "compose", "--project-name", "nexus-ops", "--env-file", ".env")
HISTORICAL_DIGEST = "f49fd8d30c701933364f1216e0725afe"
FLOORS = "163|334"


class DrillError(RuntimeError):
    pass


def run(label, args, *, stdin=None, stdout=None, env=None, timeout=180, allow_failure=False):
    result = subprocess.run(
        args, cwd=ROOT, env=env, stdin=stdin if stdin is not None else subprocess.DEVNULL,
        stdout=subprocess.PIPE if stdout is None else stdout, stderr=subprocess.PIPE, timeout=timeout, check=False,
    )
    if result.returncode and not allow_failure:
        raise DrillError(f"{label} failed (exit {result.returncode}).")
    return result


def private_store():
    STORE.mkdir(mode=0o700, exist_ok=True)
    if STORE.resolve() != STORE or not STORE.is_dir():
        raise DrillError("Backup storage must be a regular local directory.")
    if os.name == "nt":
        row = run("Current Windows identity", ("whoami", "/user", "/fo", "csv", "/nh")).stdout.decode().strip()
        sid = next(csv.reader([row]))[-1]
        if not re.fullmatch(r"S-1-[0-9-]+", sid):
            raise DrillError("Cannot verify the current Windows identity.")
        run("Protect backup directory", ("icacls.exe", str(STORE), "/inheritance:r", "/grant:r",
            f"*{sid}:(OI)(CI)F", "*S-1-5-18:(OI)(CI)F", "/remove:g", "*S-1-3-4", "*S-1-5-32-544"))
        # Verify the kernel DACL without accessing the system audit information.
        ps = (
            "$ErrorActionPreference='Stop'; $p=$env:NEXUS_BACKUP_STORE; $s=[Security.Principal.SecurityIdentifier]::new($env:NEXUS_BACKUP_SID); "
            "$system=[Security.Principal.SecurityIdentifier]::new('S-1-5-18'); $a=Get-Acl -LiteralPath $p; "
            "$r=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])); "
            "if(!$a.AreAccessRulesProtected -or $r.Count -ne 2 -or @($r|Where-Object {$_.IdentityReference.Value -notin @($s.Value,$system.Value)}).Count){exit 1}"
        )
        shell = shutil.which("pwsh.exe") or shutil.which("powershell.exe")
        if not shell:
            raise DrillError("PowerShell is required to protect backup storage on Windows.")
        run("Protected backup directory", (shell, "-NoProfile", "-NonInteractive", "-Command", ps),
            env=os.environ | {"NEXUS_BACKUP_STORE": str(STORE), "NEXUS_BACKUP_SID": sid})
    else:
        STORE.chmod(0o700)


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def archive_inventory(source, roots):
    files = {}
    with tarfile.open(fileobj=source, mode="r|gz") as archive:
        for entry in archive:
            name = entry.name.rstrip("/")
            path = PurePosixPath(name)
            if (not name or path.is_absolute() or ".." in path.parts or "\\" in name
                    or not any(name == root or name.startswith(root + "/") for root in roots)
                    or not (entry.isdir() or entry.isfile()) or name in files):
                raise DrillError("Persistent file archive contains an unexpected entry.")
            if entry.isfile():
                with archive.extractfile(entry) as content:
                    files[name] = hashlib.file_digest(content, "sha256").hexdigest()
            else:
                files[name] = None
    if not files:
        raise DrillError("Persistent file archive is empty.")
    return files


def capture(directory, name, service, argv):
    with (directory / name).open("xb") as target:
        run(name, (*COMPOSE, "exec", "-T", service, *argv), stdout=target, timeout=600)


def backup():
    private_store()
    started = time.perf_counter()
    directory = STORE / (datetime.now(UTC).strftime("%Y%m%dT%H%M%SZ") + "-" + secrets.token_hex(4))
    directory.mkdir(mode=0o700)
    complete = directory / "manifest.json"
    capture(directory, "postgres.dump", "postgres", ("sh", "-ec",
            'exec pg_dump -Fc --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"'))
    capture(directory, "postgres-roles.sql", "postgres", ("sh", "-ec",
            'exec pg_dumpall --roles-only --no-role-passwords --username="$POSTGRES_USER"'))
    capture(directory, "espocrm.sql.gz", "espocrm-db", ("bash", "-euo", "pipefail", "-c",
            'MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb-dump -uroot --single-transaction --routines --events --triggers "$MARIADB_DATABASE" | gzip -c'))
    capture(directory, "espocrm-files.tar.gz", "espocrm", ("tar", "-czf", "-", "-C", "/var/www/html", *CRM_ROOTS))
    capture(directory, "n8n-files.tar.gz", "n8n", ("tar", "-czf", "-", "-C", "/home/node", ".n8n"))
    regular = directory / "dashboard"
    regular.mkdir(mode=0o700)
    for name in RUNTIME:
        source = ROOT / ".dashboard-local" / "runtime" / name
        if source.is_file():
            shutil.copyfile(source, regular / name)
    for name in ("operator-password.txt", "action-operator-password.txt"):
        source = ROOT / ".dashboard-local" / name
        if source.is_file():
            shutil.copyfile(source, directory / name)
    shutil.copyfile(ROOT / ".env", directory / "environment")
    revision = run("Git revision", ("git", "rev-parse", "HEAD")).stdout.decode().strip()
    with (directory / "deployment.tar").open("xb") as target:
        run("Deployment manifest", ("git", "archive", "--format=tar", revision), stdout=target)
    for name, roots in (("espocrm-files.tar.gz", CRM_ROOTS), ("n8n-files.tar.gz", (".n8n",))):
        with (directory / name).open("rb") as source:
            archive_inventory(source, roots)
    entries = {p.relative_to(directory).as_posix(): {"size": p.stat().st_size, "sha256": digest(p)}
               for p in sorted(directory.rglob("*")) if p.is_file()}
    seconds = round(time.perf_counter() - started, 3)
    complete.write_text(json.dumps({"format": 1, "source_revision": revision, "files": entries,
                                    "created_utc": datetime.now(UTC).isoformat(), "backup_seconds": seconds}, indent=2),
                        encoding="utf-8")
    print(json.dumps({"backup": directory.name, "files": len(entries), "bytes": sum(e["size"] for e in entries.values()),
                      "backup_seconds": seconds}), flush=True)
    return directory


def checked_backup(name):
    private_store()
    if not re.fullmatch(r"[0-9]{8}T[0-9]{6}Z-[a-f0-9]{8}", name):
        raise DrillError("Use the generated local backup ID.")
    path = STORE / name
    if path.resolve() != path:
        raise DrillError("Backup paths must not follow links.")
    index = path / "manifest.json"
    if index.resolve() != index or not index.is_file() or index.stat().st_size > 64 * 1024:
        raise DrillError("Backup manifest is missing or invalid.")
    manifest = json.loads(index.read_text(encoding="utf-8"))
    required = {"postgres.dump", "postgres-roles.sql", "espocrm.sql.gz", "espocrm-files.tar.gz", "n8n-files.tar.gz",
                "environment", "deployment.tar", "dashboard/database-password", "dashboard/operator-verifier"}
    allowed = required | {"dashboard/" + item for item in RUNTIME} | {"operator-password.txt", "action-operator-password.txt"}
    entries = manifest["files"]
    if manifest["format"] != 1 or not required.issubset(entries) or not set(entries).issubset(allowed):
        raise DrillError("The backup manifest is incompatible or incomplete.")
    for filename, expected in entries.items():
        item = path / filename
        if item.resolve() != item or not item.is_file() or item.stat().st_size != expected["size"] or digest(item) != expected["sha256"]:
            raise DrillError("A backup file failed checksum or path verification.")
    return path


def docker(label, *args, **options):
    return run(label, ("docker", *args), **options)


def bounded_ready(label, args, timeout=80):
    until = time.monotonic() + timeout
    while time.monotonic() < until:
        if docker(label, *args, timeout=10, allow_failure=True).returncode == 0:
            return
        time.sleep(1)
    raise DrillError(f"{label} did not become ready.")


def dotenv(path):
    values = {}
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        match = re.fullmatch(r"([A-Z][A-Z0-9_]*)=(.*)", line.strip())
        if match:
            key, value = match.groups()
            values[key] = value.strip().strip("'").strip('"')
    services = ("POSTGRES_DB", "POSTGRES_NON_ROOT_USER", "POSTGRES_NON_ROOT_PASSWORD",
                "ESPOCRM_DB_NAME", "ESPOCRM_DB_USER", "ESPOCRM_DB_PASSWORD", "N8N_ENCRYPTION_KEY")
    if not all(values.get(key) for key in services):
        raise DrillError("The backup lacks required database or encryption configuration.")
    for key in ("POSTGRES_DB", "POSTGRES_NON_ROOT_USER", "ESPOCRM_DB_NAME"):
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,62}", values[key]):
            raise DrillError("The isolated drill requires simple database identifiers.")
    return values


def cleanup(kind, name):
    # Every name is generated for this invocation and registered only after successful creation.
    args = ("rm", "-fv", name) if kind == "container" else (kind, "rm", name)
    docker("Disposable resource cleanup", *args, allow_failure=True)


def restore_password(container, admin, database, user, password):
    sql = r"""\getenv restore_login RESTORE_LOGIN
\getenv restore_pass RESTORE_PASSWORD
ALTER ROLE :"restore_login" PASSWORD :'restore_pass';
"""
    result = subprocess.run(("docker", "exec", "-i", "-e", "RESTORE_LOGIN", "-e", "RESTORE_PASSWORD", container,
                             "psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-U", admin, "-d", database),
                            cwd=ROOT, input=sql.encode(), env=os.environ | {"RESTORE_LOGIN": user,
                                                                            "RESTORE_PASSWORD": password},
                            capture_output=True, check=False, timeout=30)
    if result.returncode:
        raise DrillError("A login on the isolated restore could not be reconstituted.")


def verify_concurrent_intake(container, admin, database):
    fixture = "phase7a-restore-" + secrets.token_hex(8)
    sql = f"""
      BEGIN;
      SELECT processing_status||'|'||incoming_email_id
      FROM nexus_ops.persist_valid_email('phase7a-restore','{fixture}','audit@example.test',
           'Synthetic release verification','Disposable restore fixture',clock_timestamp(),false);
      SELECT pg_sleep(1);
      COMMIT;
    """
    ready = Barrier(2, timeout=10)
    def submit():
        ready.wait()
        return docker("Concurrent fixture intake", "exec", container, "psql", "-XAtq", "-v", "ON_ERROR_STOP=1",
                      "-U", admin, "-d", database, "-c", sql, timeout=20).stdout.decode().strip().split("|")
    with ThreadPoolExecutor(max_workers=2) as workers:
        a, b = [result.result() for result in (workers.submit(submit), workers.submit(submit))]
    if sorted((a[0], b[0])) != ["accepted", "duplicate"] or a[1] != b[1]:
        raise DrillError("Concurrent disposable submissions did not converge to one record.")
    count = docker("Verify durable concurrent result", "exec", container, "psql", "-XAtq", "-v", "ON_ERROR_STOP=1",
                   "-U", admin, "-d", database, "-c",
                   "SELECT count(*) FROM nexus_ops.incoming_emails WHERE source='phase7a-restore' AND message_id="
                   + "'" + fixture + "';").stdout.strip()
    if count != b"1":
        raise DrillError("Concurrent disposable intake created duplicate records.")


def prove_restore(name):
    directory = checked_backup(name)
    config = dotenv(directory / "environment")
    start = time.perf_counter()
    prefix = PREFIX + secrets.token_hex(6)
    pg, maria, net = prefix + "-pg", prefix + "-maria", prefix + "-net"
    pgun = "restore_" + secrets.token_hex(5)
    pgdb, mdb = config["POSTGRES_DB"], config["ESPOCRM_DB_NAME"]
    isolated = os.environ | {"POSTGRES_PASSWORD": secrets.token_urlsafe(32),
                             "MARIADB_ROOT_PASSWORD": secrets.token_urlsafe(32),
                             "MARIADB_USER": config["ESPOCRM_DB_USER"], "MARIADB_PASSWORD": config["ESPOCRM_DB_PASSWORD"]}
    with ExitStack() as clean:
        for _ in range(4):
            # An unexposed /28 from the reserved benchmarking range avoids consuming
            # another default Docker pool on the shared workstation.
            subnet = f"198.19.{secrets.randbelow(256)}.{16 * secrets.randbelow(16)}/28"
            result = docker("Create restore network", "network", "create", "--internal", "--subnet", subnet, net,
                            allow_failure=True)
            if result.returncode == 0:
                break
            if b"overlap" not in result.stderr.lower():
                raise DrillError("Docker could not create an isolated restore network.")
        else:
            raise DrillError("No unused restore subnet was available.")
        clean.callback(cleanup, "network", net)
        docker("Disposable PostgreSQL", "run", "--pull", "never", "-d", "--name", pg, "--network", net,
               "--network-alias", "postgres", "-e", "POSTGRES_PASSWORD", "-e", "POSTGRES_USER=" + pgun,
               "-e", "POSTGRES_DB=" + pgdb, "postgres:18.7-alpine", env=isolated)
        clean.callback(cleanup, "container", pg)
        docker("Disposable MariaDB", "run", "--pull", "never", "-d", "--name", maria, "--network", net,
               "--network-alias", "espocrm-db", "-e", "MARIADB_ROOT_PASSWORD", "-e", "MARIADB_DATABASE=" + mdb,
               "-e", "MARIADB_USER", "-e", "MARIADB_PASSWORD", "mariadb:11.8.10", env=isolated)
        clean.callback(cleanup, "container", maria)
        bounded_ready("PostgreSQL restore readiness", ("exec", pg, "pg_isready", "-h", "127.0.0.1", "-U", pgun, "-d", pgdb))
        bounded_ready("MariaDB restore readiness", ("exec", maria, "healthcheck.sh", "--connect", "--innodb_initialized"))
        with (directory / "postgres-roles.sql").open("rb") as source:
            docker("Restore PostgreSQL roles", "exec", "-i", pg, "psql", "-Xq", "-v", "ON_ERROR_STOP=1",
                   "-U", pgun, "-d", pgdb, stdin=source)
        with (directory / "postgres.dump").open("rb") as source:
            docker("Restore PostgreSQL database", "exec", "-i", pg, "pg_restore", "--single-transaction",
                   "--exit-on-error", "-U", pgun, "-d", pgdb, stdin=source, timeout=600)
        with gzip.open(directory / "espocrm.sql.gz", "rb") as source:
            process = subprocess.Popen(("docker", "exec", "-i", maria, "sh", "-ec",
                                       'MYSQL_PWD="$MARIADB_ROOT_PASSWORD" exec mariadb -uroot "$MARIADB_DATABASE"'),
                                       cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            try:
                with process.stdin:
                    shutil.copyfileobj(source, process.stdin)
                if process.wait(timeout=300):
                    raise DrillError("MariaDB SQL restore failed.")
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
        checks = """
            SELECT count(*)||'|'||md5(string_agg(to_jsonb(q)::text,'|' ORDER BY crm_sync_id))
            FROM nexus_ops.sales_crm_sync_queue q WHERE crm_sync_id<=64 AND sync_status='pending';
            SELECT email_floor||'|'||crm_floor FROM nexus_ops.phase5d_orchestration_policy WHERE NOT live_enabled;
            SELECT count(*) FROM public.workflow_entity WHERE active AND "id" IN
              ('8Slynt5QWZyRplji','ewD5oN27OCwcmPAv','Pk4eQueT4LwS4ce7','NxOpsPh5C2SlaMon','NxOpsPh5D1CrmJob','NxOpsPh6C2Mon');
            SELECT count(*) FROM public.credentials_entity;
            SELECT count(*),max(version) FROM nexus_ops.schema_migrations;
        """
        counts = docker("Database evidence", "exec", pg, "psql", "-XAt", "-F", "|", "-v", "ON_ERROR_STOP=1",
                        "-U", pgun, "-d", pgdb, "-c", checks).stdout.decode().splitlines()
        if counts[:3] != ["42|" + HISTORICAL_DIGEST, FLOORS, "0"] or int(counts[3]) < 1:
            raise DrillError("Restore lost historical, credential or workflow evidence.")
        cred_count = int(counts[3])
        crm_query = "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=DATABASE(); SELECT COUNT(*) FROM " + chr(96) + "case" + chr(96)
        crm_count = docker("CRM metadata evidence", "exec", maria, "sh", "-ec",
            'MYSQL_PWD="$MARIADB_ROOT_PASSWORD" exec mariadb -N -uroot "$MARIADB_DATABASE" -e ' + "'" + crm_query + "'").stdout.decode().splitlines()
        if len(crm_count) != 2 or min(map(int, crm_count)) <= 0:
            raise DrillError("CRM restore lost table or Case evidence.")

        restore_password(pg, pgun, pgdb, config["POSTGRES_NON_ROOT_USER"], config["POSTGRES_NON_ROOT_PASSWORD"])
        verified_files = {}
        restored_crm_volume = prefix + "-crm-files"
        for name, roots in (("espocrm-files.tar.gz", CRM_ROOTS), ("n8n-files.tar.gz", (".n8n",))):
            volume = prefix + ("-crm-files" if name.startswith("espo") else "-n8n-files")
            docker("Create isolated file volume", "volume", "create", volume)
            clean.callback(cleanup, "volume", volume)
            mount = ("--mount", f"type=volume,source={volume},target=/recover")
            args = ("run", "--pull", "never", "--rm", "-i", "--network", "none", *mount, "postgres:18.7-alpine")
            with (directory / name).open("rb") as source:
                inventory = archive_inventory(source, roots)
                source.seek(0)
                docker("Extract isolated files", *args, "tar", "-xzf", "-", "-C", "/recover", stdin=source)
            process = subprocess.Popen(("docker", *args, "tar", "-czf", "-", "-C", "/recover", *roots),
                                       cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            try:
                with process.stdout:
                    actual = archive_inventory(process.stdout, roots)
                if process.wait(timeout=120) or actual != inventory:
                    raise DrillError("Restored persistent file hashes did not match.")
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
            verified_files[name] = sum(value is not None for value in actual.values())

        crm = prefix + "-crm"
        crm_mounts = [arg for root in CRM_ROOTS for arg in
                      ("--mount", f"type=volume,source={restored_crm_volume},target=/var/www/html/{root},volume-subpath={root}")]
        docker("Boot the restored CRM server", "run", "--pull", "never", "-d", "--name", crm, "--network", net,
               "--network-alias", "espocrm", *crm_mounts, "-e", "ESPOCRM_CONFIG_EMAIL_FORCE_USE_EXTERNAL_CLIENT=true",
               CRM_IMAGE)
        clean.callback(cleanup, "container", crm)
        bounded_ready("Restored EspoCRM application check", ("exec", crm, "bin/command", "app-check"), timeout=55)
        verify_concurrent_intake(pg, pgun, pgdb)

        n8n_env = {**isolated, "DB_TYPE": "postgresdb", "DB_POSTGRESDB_HOST": "postgres", "DB_POSTGRESDB_DATABASE": pgdb,
                   "DB_POSTGRESDB_USER": config["POSTGRES_NON_ROOT_USER"],
                   "DB_POSTGRESDB_PASSWORD": config["POSTGRES_NON_ROOT_PASSWORD"], "N8N_ENCRYPTION_KEY": config["N8N_ENCRYPTION_KEY"],
                   "N8N_DIAGNOSTICS_ENABLED": "false", "N8N_VERSION_NOTIFICATIONS_ENABLED": "false"}
        n8n = docker("Workflow and credential decryption proof", "run", "--pull", "never", "--rm", "--network", net,
                     *[arg for key in ("DB_TYPE", "DB_POSTGRESDB_HOST", "DB_POSTGRESDB_DATABASE", "DB_POSTGRESDB_USER",
                        "DB_POSTGRESDB_PASSWORD", "N8N_ENCRYPTION_KEY", "N8N_DIAGNOSTICS_ENABLED", "N8N_VERSION_NOTIFICATIONS_ENABLED")
                        for arg in ("-e", key)], "nexus-ops-n8n:2.49.8-ocr", "export:credentials", "--all", "--decrypted",
                     "--output=/dev/null", env=n8n_env, timeout=120)
        exported = re.search(rb"Successfully exported ([0-9]+) credential", n8n.stdout + n8n.stderr)
        if not exported or int(exported.group(1)) != cred_count:
            raise DrillError("The isolated n8n CLI did not confirm decryption of every restored credential.")
        runtime = directory / "dashboard"
        restore_password(pg, pgun, pgdb, "nexus_dashboard", (runtime / "database-password").read_text().strip())
        if (runtime / "action-database-password").is_file():
            restore_password(pg, pgun, pgdb, "nexus_dashboard_action",
                             (runtime / "action-database-password").read_text().strip())
        dash = prefix + "-dashboard"
        docker("Start isolated dashboard", "run", "--pull", "never", "-d", "--name", dash, "--network", net,
               "--read-only", "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
               "-e", "REPORTING_DATABASE=" + pgdb, "--mount", f"type=bind,source={runtime},target=/run/dashboard,readonly",
               "nexus-ops-dashboard:latest")
        clean.callback(cleanup, "container", dash)
        health = ("exec", dash, "python", "-c",
                  "from urllib.request import urlopen; assert urlopen('http://127.0.0.1:8000/healthz',timeout=6).status==200")
        bounded_ready("Restored dashboard with database login", health, timeout=35)
        restore_time = round(time.perf_counter() - start, 3)
        outage = time.perf_counter()
        docker("Stop only the isolated database", "stop", "--time", "3", pg)
        failure_probe = (
            "from urllib.error import HTTPError; from urllib.request import urlopen\n"
            "try: urlopen('http://127.0.0.1:8000/healthz',timeout=8)\n"
            "except HTTPError as e: assert e.code==503 and e.read()==b'{\"detail\":\"Dashboard is not ready.\"}'\n"
            "else: raise AssertionError('expected readiness failure')"
        )
        docker("Sanitized dashboard database outage", "exec", dash, "python", "-c", failure_probe)
        docker("Restart only the isolated database", "start", pg)
        bounded_ready("Dashboard recovery after isolated database outage", health, timeout=40)
        recovery_time = round(time.perf_counter() - outage, 3)
        proof = {"restore_seconds": restore_time, "database_outage_and_recovery_seconds": recovery_time,
                 "historical_pending": 42, "restored_dashboard": True, "restored_crm_app": True,
                 "duplicate_and_concurrent_intake": True,
                 "credentials_decrypted_to_null": cred_count, "migrations": counts[4], "crm_tables": int(crm_count[0]),
                 "crm_cases": int(crm_count[1]), "restored_files": verified_files}
    print(json.dumps(proof), flush=True)


def main():
    if os.name != "nt":
        os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("backup", "verify", "drill"))
    parser.add_argument("--backup-id", help="Required for verify.")
    args = parser.parse_args()
    try:
        if args.mode == "verify":
            if not args.backup_id:
                parser.error("verify requires --backup-id")
            prove_restore(args.backup_id)
        else:
            location = backup()
            if args.mode == "drill":
                prove_restore(location.name)
    except (DrillError, OSError, ValueError, KeyError, tarfile.TarError, subprocess.TimeoutExpired) as failure:
        message = str(failure) if isinstance(failure, DrillError) else type(failure).__name__
        print(f"Backup or restore did not complete: {message}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
