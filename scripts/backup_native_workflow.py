"""Export a native n8n workflow snapshot from PostgreSQL (nodes + metadata)."""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main() -> int:
    workflow_id = sys.argv[1]
    out = ROOT / sys.argv[2]
    query = f"""
SELECT jsonb_build_object(
  'id', w.id,
  'name', w.name,
  'active', w.active,
  'activeVersionId', w."activeVersionId",
  'nodes', w.nodes,
  'connections', w.connections,
  'settings', w.settings,
  'exportedAt', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
  'backupReason', 'pre-sync snapshot'
)
FROM public.workflow_entity w
WHERE w.id = '{workflow_id}';
"""
    proc = subprocess.run(
        ("docker", "compose", "exec", "-T", "postgres", "sh", "-ec",
         'psql -XAtq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'),
        cwd=ROOT,
        input=query.encode(),
        capture_output=True,
        timeout=30,
        check=False,
    )
    if proc.returncode:
        sys.stderr.write(proc.stderr.decode("utf-8", "replace"))
        return 1
    line = proc.stdout.decode("utf-8", "replace").strip()
    if not line:
        raise SystemExit(f"Workflow {workflow_id} not found.")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(json.loads(line), indent=2) + "\n", encoding="utf-8")
    print(str(out))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())