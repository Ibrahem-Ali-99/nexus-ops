"""Prepare and import the Phase 9B required workflow set into an empty n8n instance.

Sanitizes personal mailbox identifiers, forces inactive state, strips secret
credential payloads, validates the executeWorkflow dependency graph, and imports
via `n8n import:workflow` (default activeState=false).
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INVENTORY = ROOT / "release" / "phase-9b-workflow-inventory.json"
BOOTSTRAP_DIR = ROOT / "release" / "phase-9b-bootstrap" / "workflows"
PROJECT = "nexus-ops-9b-greenfield"
COMPOSE_FILE = "compose.greenfield-9b.yaml"
ENV_FILE = ".env.9b-greenfield"

GMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@gmail\.com", re.I)
PERSON_RE = re.compile(r"Ibrahem Ali <[^>\n]+>", re.I)


def compose(*args: str) -> list[str]:
    sys.path.insert(0, str(ROOT / "scripts"))
    from docker_resource_guard import greenfield_compose_argv

    return ["docker", *greenfield_compose_argv(*args, env_file=ENV_FILE, compose_file=COMPOSE_FILE)]


def sanitize_workflow(data: dict) -> dict:
    data = json.loads(json.dumps(data))
    data["active"] = False
    data.pop("activeVersionId", None)
    data.pop("versionId", None)
    for node in data.get("nodes") or []:
        creds = node.get("credentials")
        if isinstance(creds, dict):
            for key, value in list(creds.items()):
                if isinstance(value, dict):
                    creds[key] = {k: v for k, v in value.items() if k in ("id", "name")}
        # Scrub string parameters that may embed personal mailboxes.
        raw = json.dumps(node.get("parameters") or {})
        scrubbed = PERSON_RE.sub("NEXUS OPS Operator <operator@example.com>", raw)
        scrubbed = GMAIL_RE.sub("operator-mailbox@example.com", scrubbed)
        node["parameters"] = json.loads(scrubbed)
    return data


def collect_execute_refs(data: dict) -> set[str]:
    refs: set[str] = set()
    for node in data.get("nodes") or []:
        if node.get("type") != "n8n-nodes-base.executeWorkflow":
            continue
        wf = (node.get("parameters") or {}).get("workflowId")
        if isinstance(wf, dict):
            value = wf.get("value")
            if value:
                refs.add(str(value))
        elif wf:
            refs.add(str(wf))
    return refs


def prepare() -> dict:
    inventory = json.loads(INVENTORY.read_text(encoding="utf-8"))
    BOOTSTRAP_DIR.mkdir(parents=True, exist_ok=True)
    for stale in BOOTSTRAP_DIR.glob("*.json"):
        stale.unlink()

    prepared = []
    graph = {}
    missing_files = []
    for item in inventory["workflows"]:
        src = ROOT / item["export"]
        if not src.is_file():
            missing_files.append(item["export"])
            continue
        data = json.loads(src.read_text(encoding="utf-8-sig"))
        if data.get("id") != item["id"]:
            raise SystemExit(f"Export id mismatch for {item['export']}: {data.get('id')} != {item['id']}")
        clean = sanitize_workflow(data)
        refs = sorted(collect_execute_refs(clean))
        graph[item["id"]] = refs
        dest = BOOTSTRAP_DIR / f"{item['id']}.json"
        dest.write_text(json.dumps(clean, indent=2) + "\n", encoding="utf-8", newline="\n")
        gmail_hits = len(GMAIL_RE.findall(dest.read_text(encoding="utf-8")))
        prepared.append(
            {
                "id": item["id"],
                "name": item["name"],
                "file": str(dest.relative_to(ROOT)).replace("\\", "/"),
                "source": item["export"],
                "execute_workflow_refs": refs,
                "must_remain_inactive": bool(item.get("must_remain_inactive")),
                "gmail_remaining": gmail_hits,
            }
        )

    if missing_files:
        raise SystemExit("Missing workflow exports:\n- " + "\n- ".join(missing_files))

    known = {item["id"] for item in inventory["workflows"]}
    unresolved = sorted(
        {
            ref
            for refs in graph.values()
            for ref in refs
            if ref not in known
        }
    )
    report = {
        "kind": "phase_9b_workflow_bootstrap_prepare",
        "count": len(prepared),
        "expected": len(inventory["workflows"]),
        "unresolved_execute_refs": unresolved,
        "workflows": prepared,
        "bootstrap_dir": str(BOOTSTRAP_DIR.relative_to(ROOT)).replace("\\", "/"),
    }
    if unresolved:
        raise SystemExit(json.dumps(report, indent=2))
    if any(item["gmail_remaining"] for item in prepared):
        raise SystemExit("Sanitization left @gmail.com identifiers")
    (ROOT / "eval" / "results" / "phase-9b-workflow-bootstrap-prepare.json").write_text(
        json.dumps(report, indent=2) + "\n", encoding="utf-8"
    )
    print(json.dumps(report, indent=2))
    return report


def ensure_owner(email: str, password: str) -> None:
    # Fresh n8n requires owner setup before CLI import.
    setup = {
        "email": email,
        "firstName": "NEXUS",
        "lastName": "Ops",
        "password": password,
    }
    payload = json.dumps(setup)
    proc = subprocess.run(
        compose(
            "exec",
            "-T",
            "n8n",
            "node",
            "-e",
            (
                "const http=require('http');"
                f"const body={payload!r};"
                "const req=http.request({hostname:'127.0.0.1',port:5678,path:'/rest/owner/setup',"
                "method:'POST',headers:{'Content-Type':'application/json','Content-Length':Buffer.byteLength(body)}},"
                "res=>{let d='';res.on('data',c=>d+=c);res.on('end',()=>{console.log(res.statusCode+' '+d);"
                "process.exit(res.statusCode>=200 && res.statusCode<300 || res.statusCode===400 ? 0 : 1);});});"
                "req.on('error',e=>{console.error(e);process.exit(1);});req.write(body);req.end();"
            ),
        ),
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    print(proc.stdout or proc.stderr)
    if proc.returncode != 0:
        raise SystemExit("n8n owner setup failed")


def import_workflows() -> None:
    # Default CLI behavior deactivates imported workflows.
    proc = subprocess.run(
        compose(
            "exec",
            "-T",
            "n8n",
            "n8n",
            "import:workflow",
            "--separate",
            "--input=/opt/nexus-ops/bootstrap/workflows",
        ),
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    print(proc.stdout)
    if proc.stderr:
        print(proc.stderr, file=sys.stderr)
    if proc.returncode != 0:
        raise SystemExit("workflow import failed")


def verify_graph_and_inactive() -> dict:
    inventory = json.loads(INVENTORY.read_text(encoding="utf-8"))
    required = [item["id"] for item in inventory["workflows"]]
    inactive = set(inventory["inactive_by_default"])
    ids_sql = ",".join(f"'{workflow_id}'" for workflow_id in required)
    query = f"""
    SELECT jsonb_agg(jsonb_build_object(
      'id', id,
      'name', name,
      'active', active,
      'published', ("activeVersionId" IS NOT NULL)
    ) ORDER BY id)
    FROM public.workflow_entity
    WHERE id IN ({ids_sql});
    """
    env_path = ROOT / ENV_FILE
    admin = "nexus_admin"
    database = "n8n"
    for line in env_path.read_text(encoding="utf-8").splitlines():
        if line.startswith("POSTGRES_USER="):
            admin = line.split("=", 1)[1].strip()
        if line.startswith("POSTGRES_DB="):
            database = line.split("=", 1)[1].strip()
    proc = subprocess.run(
        compose("exec", "-T", "postgres", "psql", "-Atq", "-U", admin, "-d", database, "-c", query),
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise SystemExit(proc.stderr or "unable to verify workflows")
    rows = json.loads(proc.stdout.strip() or "[]")
    present = {row["id"] for row in rows}
    missing = sorted(set(required) - present)
    unexpected_active = sorted(
        row["id"] for row in rows if row["id"] in inactive and (row["active"] or row["published"])
    )
    # Recompute dependency graph from prepared bootstrap files.
    graph = {}
    for path in BOOTSTRAP_DIR.glob("*.json"):
        data = json.loads(path.read_text(encoding="utf-8"))
        graph[data["id"]] = sorted(collect_execute_refs(data))
    unresolved = sorted({ref for refs in graph.values() for ref in refs if ref not in present})
    report = {
        "kind": "phase_9b_workflow_bootstrap_verify",
        "required": len(required),
        "present": len(present),
        "missing": missing,
        "unexpected_active_inactive_set": unexpected_active,
        "unresolved_execute_refs": unresolved,
        "all_imported_inactive": all(not row["active"] and not row["published"] for row in rows),
        "ok": not missing and not unexpected_active and not unresolved,
    }
    (ROOT / "eval" / "results" / "phase-9b-workflow-bootstrap-verify.json").write_text(
        json.dumps(report, indent=2) + "\n", encoding="utf-8"
    )
    print(json.dumps(report, indent=2))
    if not report["ok"]:
        raise SystemExit(1)
    return report


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["prepare", "owner-setup", "import", "verify", "all"])
    parser.add_argument("--owner-email", default="greenfield-owner@example.com")
    parser.add_argument("--owner-password", default="Greenfield-Owner-9b!")
    args = parser.parse_args()

    if args.command in {"prepare", "all"}:
        prepare()
    if args.command in {"owner-setup", "all"}:
        ensure_owner(args.owner_email, args.owner_password)
    if args.command in {"import", "all"}:
        import_workflows()
    if args.command in {"verify", "all"}:
        verify_graph_and_inactive()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
