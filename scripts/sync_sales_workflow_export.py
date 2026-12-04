"""Copy sales Code-node jsCode from the TypeScript source into the n8n export."""
from __future__ import annotations

import codecs
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TS = ROOT / "workflows" / "nexus-ops-sales-lead-processing-phase-5a.ts"
EXPORT = ROOT / "workflows" / "nexus-ops-sales-lead-processing-phase-5a.export.json"


def extract_js() -> dict[str, str]:
    text = TS.read_text(encoding="utf-8")
    wanted = {"Prepare Sales Extraction Request", "Validate Sales Extraction"}
    pairs = re.findall(
        r"name: '(Prepare Sales Extraction Request|Validate Sales Extraction)',\n.*?jsCode: `(.*?)`,\n",
        text,
        flags=re.S,
    )
    out = {name: codecs.decode(block, "unicode_escape") for name, block in pairs}
    if out.keys() != wanted:
        raise SystemExit(f"Unexpected jsCode blocks: {sorted(out)}")
    return out


def main() -> None:
    mapping = extract_js()
    export = json.loads(EXPORT.read_text(encoding="utf-8-sig"))
    for node in export["nodes"]:
        if node.get("name") in mapping:
            node.setdefault("parameters", {})["jsCode"] = mapping[node["name"]]
    EXPORT.write_text(json.dumps(export, indent=2) + "\n", encoding="utf-8")
    print("updated", EXPORT.name, list(mapping))


if __name__ == "__main__":
    main()
