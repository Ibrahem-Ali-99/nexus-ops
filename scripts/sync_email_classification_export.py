"""Copy email-classification Code-node jsCode from the TypeScript source into the export."""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TS = ROOT / "workflows" / "nexus-ops-email-classification-phase-2.3b.ts"
EXPORT = ROOT / "workflows" / "nexus-ops-email-classification-phase-2.3b.json"
NAMES = {
    "Prepare Classification Request",
    "Validate Classification Response",
    "Format Classification Outcome",
    "Format Classification Review Outcome",
}


def decode_template(block: str) -> str:
    """Undo only template-literal escapes. Keep regex escapes such as \\b and \\s."""
    output = []
    index = 0
    while index < len(block):
        if block[index] == "\\" and index + 1 < len(block) and block[index + 1] in "\\`$":
            output.append(block[index + 1])
            index += 2
            continue
        output.append(block[index])
        index += 1
    return "".join(output)


def extract_js() -> dict[str, str]:
    text = TS.read_text(encoding="utf-8")
    out = {}
    for part in re.split(r"\n    name: '", text)[1:]:
        name, _, rest = part.partition("'")
        match = re.search(r"jsCode: `(.*?)`\s*[,}]", rest, flags=re.S)
        if name in NAMES and match:
            out[name] = decode_template(match.group(1))
    if set(out) != NAMES:
        raise SystemExit(f"Unexpected jsCode blocks: {sorted(out)}")
    return out


def main() -> None:
    mapping = extract_js()
    export = json.loads(EXPORT.read_text(encoding="utf-8-sig"))
    for node in export["nodes"]:
        if node.get("name") in mapping:
            node.setdefault("parameters", {})["jsCode"] = mapping[node["name"]]
    EXPORT.write_text(json.dumps(export, indent=2) + "\n", encoding="utf-8")
    print("updated", EXPORT.name)


if __name__ == "__main__":
    main()
