"""Inspect reachable Git blobs for configured secrets and common token formats."""

import json
import argparse
import re
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PATTERNS = {
    "private-key": rb"-----BEGIN (?:RSA |DSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----",
    "github-token": rb"\b(?:gh[pousr]_[A-Za-z0-9]{36,255}|github_pat_[A-Za-z0-9_]{65,255})\b",
    "google-oauth-token": rb"\b(?:ya29\.[A-Za-z0-9_-]{40,}|1//[A-Za-z0-9_=-]{40,})\b",
    "telegram-bot-token": rb"(?<!\d)\d{7,13}:[A-Za-z0-9_-]{35}(?![A-Za-z0-9_-])",
    "cloud-access-key": rb"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b",
    "signed-token": rb"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{24,}\b",
}
SECRET_KEYS = re.compile(r"(?:PASSWORD|ENCRYPTION_KEY|ACCESS_TOKEN|API_KEY|CLIENT_SECRET)$")
PRIVATE_FILES = ("operator-password.txt", "action-operator-password.txt", "runtime/database-password",
                 "runtime/action-database-password", "runtime/operator-verifier", "runtime/action-verifier")


def git(*args):
    return subprocess.check_output(("git", *args), cwd=ROOT, stderr=subprocess.DEVNULL)


def configured_values():
    values = {}
    configuration = ROOT / ".env"
    if configuration.is_file():
        for line in configuration.read_text(encoding="utf-8-sig").splitlines():
            key, sep, value = line.partition("=")
            value = value.strip().strip("'").strip('"')
            if sep and SECRET_KEYS.search(key) and len(value) >= 12 and not value.startswith("CHANGE_ME_"):
                values["configured:" + key] = value.encode()
    for name in PRIVATE_FILES:
        file = ROOT / ".dashboard-local" / name
        if file.is_file() and len(value := file.read_bytes().strip()) >= 12:
            values["dashboard:" + name] = value
    return values


def runtime_locations(secrets, patterns):
    checks = []
    for service in ("postgres", "n8n", "ollama", "dashboard", "espocrm-db", "espocrm", "espocrm-daemon"):
        args = ("docker", "compose", "--profile", "dashboard", "--profile", "crm", "logs",
                "--no-color", "--tail", "2000", service)
        result = subprocess.run(args, cwd=ROOT, capture_output=True, check=False, timeout=30)
        if result.returncode:
            raise RuntimeError(f"Cannot inspect logs for {service}")
        checks.append(("logs:" + service, result.stdout))
    sql = """
    SELECT jsonb_build_object('execution_id',id,'mode',mode,'status',status,'workflow', "workflowId",
       'retry_of',"retryOf",'tracing',left(coalesce("tracingContext"::text,''),16384))::text
    FROM public.execution_entity ORDER BY id DESC LIMIT 3000;
    """
    result = subprocess.run(("docker", "compose", "exec", "-T", "postgres", "sh", "-ec",
        'psql -XAtq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'),
        cwd=ROOT, input=sql.encode(), capture_output=True, check=False, timeout=30)
    if result.returncode:
        raise RuntimeError("Cannot inspect native execution metadata")
    checks.append(("native execution metadata", result.stdout))
    findings = []
    for label, data in checks:
        categories = [k for k, value in secrets.items() if value in data]
        categories.extend(k for k, pattern in patterns.items() if pattern.search(data))
        if categories:
            findings.append({"location": label, "types": sorted(set(categories))})
    return {"inspected_sources": len(checks), "findings": findings}


def report(runtime=False):
    secrets = configured_values()
    patterns = {key: re.compile(value) for key, value in PATTERNS.items()}
    references = {}
    for line in git("rev-list", "--objects", "--all", "HEAD").splitlines():
        oid, _, path = line.partition(b" ")
        if path:
            references[oid] = path
    if not references:
        raise RuntimeError("No reachable Git paths")

    inspected = 0
    hits = []
    process = subprocess.Popen(("git", "cat-file", "--batch"), cwd=ROOT, stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    try:
        for oid, path in references.items():
            process.stdin.write(oid + b"\n")
            process.stdin.flush()
            header = process.stdout.readline().split()
            if len(header) != 3:
                raise RuntimeError("Invalid Git object metadata")
            _, kind, size = header
            body = process.stdout.read(int(size))
            if process.stdout.read(1) != b"\n":
                raise RuntimeError("Incomplete object read")
            if kind != b"blob":
                continue
            inspected += 1
            categories = [k for k, value in secrets.items() if value in body or value in path]
            categories.extend(k for k, pattern in patterns.items() if pattern.search(body) or pattern.search(path))
            if categories:
                safe_path = path
                for value in secrets.values():
                    safe_path = safe_path.replace(value, b"[redacted]")
                for pattern in patterns.values():
                    safe_path = pattern.sub(b"[redacted]", safe_path)
                hits.append({"blob": oid.decode()[:12], "path": safe_path.decode(errors="replace"), "types": sorted(set(categories))})
        process.stdin.close()
        if process.wait(timeout=20):
            raise RuntimeError("Git object scan failed")
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
    activity = runtime_locations(secrets, patterns) if runtime else {}
    print(json.dumps({"reachable_blobs": inspected, "configured_secrets_checked": len(secrets), "findings": hits,
                      "runtime": activity}, indent=2))
    return int(bool(hits or activity.get("findings")))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", action="store_true", help="Also check bounded local service logs and execution metadata.")
    sys.exit(report(parser.parse_args().runtime))
