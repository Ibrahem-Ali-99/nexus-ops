"""Force-load Phase 9C harness workflows into greenfield n8n postgres."""
from __future__ import annotations

import json
import subprocess
import sys
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HARNESS = ROOT / "release" / "phase-9c-acceptance" / "workflows"


def psql(sql: str) -> str:
    cmd = [
        "docker",
        "compose",
        "--project-name",
        "nexus-ops-9b-greenfield",
        "--env-file",
        ".env.9b-greenfield",
        "-f",
        "compose.greenfield-9b.yaml",
        "exec",
        "-T",
        "postgres",
        "psql",
        "-v",
        "ON_ERROR_STOP=1",
        "-Atq",
        "-U",
        "nexus_admin",
        "-d",
        "n8n",
        "-f",
        "-",
    ]
    proc = subprocess.run(cmd, cwd=ROOT, input=sql, text=True, capture_output=True)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr or proc.stdout or "psql failed")
    return proc.stdout


def main() -> int:
    pg_id = psql("SELECT id FROM public.credentials_entity WHERE name='NEXUS OPS PostgreSQL' LIMIT 1;").strip()
    loaded = []
    for path in sorted(HARNESS.glob("NxOpsPh9c*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        text = json.dumps(data)
        if pg_id:
            text = text.replace("cPw9euE6cBxoeBJR", pg_id)
        data = json.loads(text)
        wid = data["id"]
        version_id = str(uuid.uuid4())
        payload = {
            "id": wid,
            "name": data["name"],
            "active": False,
            "nodes": data["nodes"],
            "connections": data.get("connections") or {},
            "settings": data.get("settings") or {"executionOrder": "v1"},
            "meta": data.get("meta") or {"phase": "9C"},
            "nodeGroups": data.get("nodeGroups") or [],
            "versionId": version_id,
        }
        # Use dollar-quoting via hex escape to avoid SQL injection/quoting issues.
        blob = json.dumps(payload)
        hex_blob = blob.encode("utf-8").hex()
        sql = f"""
        DELETE FROM public.shared_workflow WHERE "workflowId" = '{wid}';
        DELETE FROM public.workflow_history WHERE "workflowId" = '{wid}';
        DELETE FROM public.workflow_entity WHERE id = '{wid}';
        WITH src AS (
          SELECT convert_from(decode('{hex_blob}', 'hex'), 'utf8')::jsonb AS j
        )
        INSERT INTO public.workflow_entity (
          id, name, active, nodes, connections, settings, meta, "versionId",
          "createdAt", "updatedAt", "isArchived", "nodeGroups", "triggerCount"
        )
        SELECT
          j->>'id',
          j->>'name',
          false,
          j->'nodes',
          j->'connections',
          j->'settings',
          j->'meta',
          j->>'versionId',
          CURRENT_TIMESTAMP,
          CURRENT_TIMESTAMP,
          false,
          coalesce(j->'nodeGroups', '[]'::jsonb),
          0
        FROM src;
        """
        psql(sql)
        # History row required for n8n versioned publish/activate APIs.
        hist = {
            "versionId": version_id,
            "workflowId": wid,
            "authors": "phase-9c-harness",
            "name": data["name"],
            "nodes": data["nodes"],
            "connections": data.get("connections") or {},
            "settings": data.get("settings") or {"executionOrder": "v1"},
            "nodeGroups": data.get("nodeGroups") or [],
        }
        hist_hex = json.dumps(hist).encode("utf-8").hex()
        psql(
            f"""
            WITH src AS (
              SELECT convert_from(decode('{hist_hex}', 'hex'), 'utf8')::jsonb AS j
            )
            INSERT INTO public.workflow_history (
              "versionId", "workflowId", authors, name, nodes, connections, settings,
              "createdAt", "updatedAt", autosaved, "nodeGroups"
            )
            SELECT
              j->>'versionId',
              j->>'workflowId',
              j->>'authors',
              j->>'name',
              j->'nodes',
              j->'connections',
              j->'settings',
              CURRENT_TIMESTAMP,
              CURRENT_TIMESTAMP,
              false,
              coalesce(j->'nodeGroups', '[]'::jsonb)
            FROM src
            ON CONFLICT ("versionId") DO NOTHING;
            """
        )
        # n8n CLI execute requires SharedWorkflow ownership rows.
        project_id = psql("SELECT id FROM public.project WHERE type='personal' ORDER BY \"createdAt\" LIMIT 1;").strip()
        if project_id:
            psql(
                f"""
                INSERT INTO public.shared_workflow ("workflowId", "projectId", role, "createdAt", "updatedAt")
                VALUES ('{wid}', '{project_id}', 'workflow:owner', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
                ON CONFLICT DO NOTHING;
                """
            )
        loaded.append(wid)
    verify = psql(
        "SELECT id||'|'||(nodes::text LIKE '%Fixture%') "
        "FROM public.workflow_entity WHERE id LIKE 'NxOpsPh9c%' ORDER BY id;"
    )
    print(json.dumps({"loaded": loaded, "verify": verify.strip().splitlines()}, indent=2))
    if not all(("|t" in line) or line.endswith("|true") for line in verify.strip().splitlines() if line):
        return 1
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(exc, file=sys.stderr)
        raise SystemExit(1)
