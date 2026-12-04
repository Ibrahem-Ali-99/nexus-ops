"""Patch greenfield Business Router sales ID coercions and republish."""
from __future__ import annotations

import json
import subprocess
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WID = "Hej2pv2UknkRax4L"


def psql(sql: str) -> str:
    cmd = [
        "docker", "compose", "--project-name", "nexus-ops-9b-greenfield",
        "--env-file", ".env.9b-greenfield", "-f", "compose.greenfield-9b.yaml",
        "exec", "-T", "postgres", "psql", "-v", "ON_ERROR_STOP=1", "-Atq",
        "-U", "nexus_admin", "-d", "n8n", "-f", "-",
    ]
    p = subprocess.run(cmd, cwd=ROOT, input=sql, text=True, capture_output=True)
    if p.returncode:
        raise SystemExit(p.stderr or p.stdout)
    return p.stdout


# Load nodes, patch sales executeWorkflow number mappings, write back with new versionId.
raw = psql(f'SELECT nodes::text FROM workflow_entity WHERE id=\'{WID}\';')
nodes = json.loads(raw)
changed = False
for node in nodes:
    if node.get("name") != "Run Sales Lead Processing":
        continue
    value = (((node.get("parameters") or {}).get("workflowInputs") or {}).get("value") or {})
    for key in ("incoming_email_id", "routing_attempt_id", "classification_result_id", "sales_lead_id"):
        expr = value.get(key)
        if isinstance(expr, str) and expr.startswith("={{") and "Number(" not in expr:
            inner = expr[3:-2].strip()  # strip ={{ }}
            value[key] = f"={{{{ Number({inner}) }}}}"
            changed = True
    break

if not changed:
    print(json.dumps({"ok": True, "changed": False}))
else:
    import uuid

    version_id = str(uuid.uuid4())
    hex_nodes = json.dumps(nodes).encode().hex()
    psql(
        f"""
        UPDATE workflow_entity
           SET nodes = convert_from(decode('{hex_nodes}', 'hex'), 'utf8')::json,
               "versionId" = '{version_id}',
               "updatedAt" = CURRENT_TIMESTAMP
         WHERE id = '{WID}';
        INSERT INTO workflow_history (
          "versionId", "workflowId", authors, name, nodes, connections, settings,
          "createdAt", "updatedAt", autosaved, "nodeGroups"
        )
        SELECT '{version_id}', id, 'phase-9c', name, nodes, connections, settings,
               CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, false, coalesce("nodeGroups", '[]'::json)
          FROM workflow_entity WHERE id = '{WID}';
        """
    )
    # Republish
    body = json.dumps(
        {"emailOrLdapLoginId": "greenfield-owner@example.com", "password": "Greenfield-Owner-9b!"}
    ).encode()
    req = urllib.request.Request(
        "http://127.0.0.1:5779/rest/login",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        token = None
        for h in resp.headers.get_all("Set-Cookie") or []:
            if h.startswith("n8n-auth="):
                token = h.split(";", 1)[0].split("=", 1)[1]
    act = urllib.request.Request(
        f"http://127.0.0.1:5779/rest/workflows/{WID}/activate",
        data=json.dumps({"versionId": version_id}).encode(),
        headers={"Content-Type": "application/json", "Cookie": f"n8n-auth={token}"},
        method="POST",
    )
    with urllib.request.urlopen(act, timeout=60) as resp:
        print(json.dumps({"ok": True, "changed": True, "versionId": version_id, "status": resp.status}))
