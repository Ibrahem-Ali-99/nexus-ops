"""Apply Phase 7B.3D adopted sales/support prompts to repository workflow exports."""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SALES_EXPORT = ROOT / "workflows" / "nexus-ops-sales-lead-processing-phase-5a.export.json"
SUPPORT_EXPORT = ROOT / "workflows" / "nexus-ops-support-ticket-processing-phase-5c-2.export.json"
BACKUP = ROOT / "workflows" / "backups" / "phase-7b-3d"
ADOPTED = ROOT / "eval" / "configs" / "sales-support-candidates-adopted.json"


def patch_sales_prompt(code: str, prompt: str, version: str) -> str:
    if "phase-7b-3d-sales-evidence-v1" in code and version.startswith("phase-7b-3d"):
        return code
    code = re.sub(
        r"const systemPrompt = '[^']*';",
        f"const systemPrompt = {json.dumps(prompt)};",
        code,
        count=1,
    )
    code = re.sub(
        r"prompt_version: '[^']+'",
        f"prompt_version: {json.dumps(version)}",
        code,
        count=1,
    )
    return code


def patch_support_prepare(code: str, instructions: str) -> str:
    needle = "messages: [{ role: 'system', content:"
    if "phase-7b-3d-support-grounded-v1" in code:
        return code
    if needle not in code:
        return code
    return re.sub(
        r"messages: \[\{ role: 'system', content: [^,]+,",
        f"messages: [{{ role: 'system', content: {json.dumps(instructions)},",
        code,
        count=1,
    )


def main() -> int:
    if not ADOPTED.exists():
        raise SystemExit("Missing adopted candidate config; run selection + merge first.")
    config = json.loads(ADOPTED.read_text(encoding="utf-8"))
    adopted = next(c for c in config["candidates"] if c["id"] == "adopted")
    BACKUP.mkdir(parents=True, exist_ok=True)
    for src, name in ((SALES_EXPORT, "sales-lead-phase-5a-pre-7b3d.json"), (SUPPORT_EXPORT, "support-ticket-phase-5c-2-pre-7b3d.json")):
        dest = BACKUP / name
        if not dest.exists():
            dest.write_text(src.read_text(encoding="utf-8-sig"), encoding="utf-8")
    sales = json.loads(SALES_EXPORT.read_text(encoding="utf-8-sig"))
    for node in sales["nodes"]:
        if node.get("name") == "Prepare Sales Extraction Request":
            node["parameters"]["jsCode"] = patch_sales_prompt(
                node["parameters"]["jsCode"],
                adopted["sales"]["system_prompt"],
                adopted["sales"]["prompt_version"],
            )
    SALES_EXPORT.write_text(json.dumps(sales, indent=2) + "\n", encoding="utf-8")
    support = json.loads(SUPPORT_EXPORT.read_text(encoding="utf-8-sig"))
    for node in support["nodes"]:
        if node.get("name") == "Prepare Bounded Support Extraction":
            node["parameters"]["jsCode"] = patch_support_prepare(
                node["parameters"]["jsCode"],
                adopted["support"]["instructions"],
            )
    SUPPORT_EXPORT.write_text(json.dumps(support, indent=2) + "\n", encoding="utf-8")
    print("applied 7B.3D prompts to sales and support exports")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())