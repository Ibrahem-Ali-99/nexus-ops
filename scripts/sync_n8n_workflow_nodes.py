"""Replace native unpublished workflow nodes from a repository export. Does not publish."""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main() -> None:
    export_path = ROOT / sys.argv[1]
    export = json.loads(export_path.read_text(encoding="utf-8-sig"))
    workflow_id = export["id"]
    payload = json.dumps(export["nodes"])
    sql = (
        "UPDATE public.workflow_entity SET nodes = $payload$"
        + payload
        + "$payload$::jsonb WHERE id = '"
        + workflow_id
        + "';\n"
        "UPDATE public.workflow_history AS h SET nodes = $payload$"
        + payload
        + "$payload$::jsonb FROM public.workflow_entity AS w "
        "WHERE h.\"workflowId\" = w.id AND h.\"versionId\" = w.\"activeVersionId\" "
        "AND w.id = '"
        + workflow_id
        + "';\n"
        "SELECT id::text || ',' || active::text || ',' || (\"activeVersionId\" IS NOT NULL)::text "
        "FROM public.workflow_entity WHERE id = '" + workflow_id + "';"
    )
    proc = subprocess.run(
        ("docker", "compose", "exec", "-T", "postgres", "sh", "-ec",
         'psql -XAtq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'),
        cwd=ROOT,
        input=sql.encode("utf-8"),
        capture_output=True,
        timeout=30,
        check=False,
    )
    if proc.returncode:
        sys.stderr.write(proc.stderr.decode("utf-8", "replace"))
        raise SystemExit("Native workflow node sync failed.")
    print(proc.stdout.decode("utf-8", "replace").strip())


if __name__ == "__main__":
    main()
