"""Compare installed NEXUS OPS workflow behavior with repository exports."""

import json
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
INACTIVE = ("8Slynt5QWZyRplji", "ewD5oN27OCwcmPAv", "Pk4eQueT4LwS4ce7", "NxOpsPh5D1CrmJob",
            "NxOpsPh5C2SlaMon", "NxOpsPh6C1Rec", "NxOpsPh6C1Cb", "NxOpsPh6C2Mon", "NxOpsPh7ADoc")
NODE_FIELDS = ("parameters", "credentials", "typeVersion", "disabled", "alwaysOutputData", "onError",
               "retryOnFail", "maxTries", "waitBetweenTries", "executeOnce", "webhookId")
WORKFLOW_FIELDS = ("executionOrder", "executionTimeout", "timezone", "errorWorkflow", "callerPolicy",
                   "callerIds", "saveDataErrorExecution", "saveDataSuccessExecution", "saveExecutionProgress",
                   "saveManualExecutions")


def normalized_nodes(nodes):
    result = {}
    for node in nodes:
        name = node["name"]
        config = {key: node[key] for key in NODE_FIELDS if key in node and node[key] not in ({}, None, False)}
        config["type"] = node["type"].removeprefix("CUSTOM.")
        result[name] = config
    return result


def normalize(workflow):
    return {
        "nodes": normalized_nodes(workflow["nodes"]),
        "connections": workflow["connections"],
        "settings": {key: value for key, value in (workflow.get("settings") or {}).items() if key in WORKFLOW_FIELDS},
    }


def read_native():
    inactive = ",".join(f"'{workflow}'" for workflow in INACTIVE)
    query = f"""
      SELECT jsonb_build_object('id',w.id,'name',w.name,'active',w.active,'published',w."activeVersionId",
                                'nodes',CASE WHEN w.active THEN v.nodes ELSE w.nodes END,
                                'connections',CASE WHEN w.active THEN v.connections ELSE w.connections END,
                                'settings',coalesce(w.settings::jsonb,'{{}}'::jsonb) ||
                                    coalesce(CASE WHEN w.active THEN v.settings::jsonb END,'{{}}'::jsonb))
      FROM public.workflow_entity w
      LEFT JOIN public.workflow_history v ON v."workflowId"=w.id AND v."versionId"=w."activeVersionId"
      WHERE (w.active AND w.name LIKE 'NEXUS OPS | %') OR w.id IN ({inactive})
      ORDER BY w.id;
    """
    # Graphs stay in this process. Report only file paths, workflow IDs and differing field names.
    proc = subprocess.run(("docker", "compose", "exec", "-T", "postgres", "sh", "-ec",
                           'psql -XAtq -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f -'),
                          cwd=ROOT, input=query.encode(), capture_output=True, timeout=30, check=False)
    if proc.returncode:
        raise RuntimeError("Unable to read native workflow metadata.")
    return [json.loads(line) for line in proc.stdout.splitlines()]


def main():
    files = {}
    for path in (ROOT / "workflows").glob("*.json"):
        workflow = json.loads(path.read_text(encoding="utf-8-sig"))
        if isinstance(workflow, dict) and workflow.get("name") and "nodes" in workflow:
            files.setdefault(workflow.get("id") or workflow["name"], []).append((path.name, normalize(workflow)))
    installed = read_native()
    outcomes = []
    for workflow in installed:
        ref = workflow["id"]
        actual = normalize(workflow)
        candidates = files.get(ref, []) + files.get(workflow["name"], [])
        if not candidates:
            outcomes.append({"workflow": ref, "status": "export_missing"})
            continue
        if ref in INACTIVE and (workflow["active"] or workflow["published"]):
            outcomes.append({"workflow": ref, "status": "unexpected_publication"})
            continue
        ranked = sorted((sum(actual[key] != candidate[key] for key in actual), name, candidate)
                        for name, candidate in candidates)
        count, filename, best = ranked[0]
        details = {"workflow": ref, "active": workflow["active"], "export": filename,
                   "status": "parity" if count == 0 else "drift"}
        if count:
            names = actual["nodes"].keys() | best["nodes"].keys()
            details["different_nodes"] = sorted(name for name in names if actual["nodes"].get(name) != best["nodes"].get(name))
            details["sections"] = [key for key in actual if actual[key] != best[key]]
        outcomes.append(details)
    missing = set(INACTIVE) - {workflow["id"] for workflow in installed}
    outcomes.extend({"workflow": ref, "status": "native_missing"} for ref in sorted(missing))
    print(json.dumps(outcomes, indent=2))
    return int(any(item["status"] != "parity" for item in outcomes))


if __name__ == "__main__":
    sys.exit(main())
