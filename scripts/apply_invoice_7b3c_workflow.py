"""Install the selected Phase 7B.3C invoice extraction prompt into the processing workflow export."""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXPORT = ROOT / "workflows" / "nexus-ops-invoice-processing-phase-4d.export.json"
BACKUP_DIR = ROOT / "workflows" / "backups" / "phase-7b-3c"
BACKUP = BACKUP_DIR / "invoice-processing-phase-4d-v1.json"
CONFIG = ROOT / "eval" / "configs" / "invoice-candidates-v1.json"
UNTRUSTED = (ROOT / "lib" / "nexus_ops_untrusted_text.js").read_text(encoding="utf-8")
INSPECT = UNTRUSTED.split("function sanitizeUntrustedBody")[0].replace("'use strict';\n\n", "").strip() + "\n"


def candidate_prompts() -> tuple[str, str, str]:
    config = json.loads(CONFIG.read_text(encoding="utf-8"))
    item = next(row for row in config["candidates"] if row["id"] == "boundaries")
    system = item["system_prompt"]
    header = f"{system} {item['header_suffix']}"
    line = f"{system} {item['line_suffix']}"
    return item["prompt_version"], header, line


def main() -> None:
    version, header_prompt, line_prompt = candidate_prompts()
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    if not BACKUP.exists():
        BACKUP.write_text(EXPORT.read_text(encoding="utf-8-sig"), encoding="utf-8")
    export = json.loads(EXPORT.read_text(encoding="utf-8-sig"))
    node = next(item for item in export["nodes"] if item["name"] == "Prepare Invoice Extraction Request")
    code = node["parameters"]["jsCode"]
    code = re.sub(
        r"prompt_version: '[^']+'",
        f"prompt_version: '{version}'",
        code,
        count=1,
    )
    code = re.sub(
        r"const headerPrompt = [^;]+;",
        "const headerPrompt = " + json.dumps(header_prompt) + ";",
        code,
        count=1,
    )
    code = re.sub(
        r"const linePrompt = [^;]+;",
        "const linePrompt = " + json.dumps(line_prompt) + ";",
        code,
        count=1,
    )
    if "inspectUntrustedText" not in code:
        insert_after = "const rawText = typeof input.extracted_text === 'string' ? input.extracted_text : '';\n"
        inspect_block = insert_after + INSPECT + "const strong = inspectUntrustedText(rawText);\n"
        code = code.replace(insert_after, inspect_block, 1)
        code = code.replace(
            "const promptInjectionDetected = promptInjectionPatterns.some((pattern) => pattern.test(rawText));",
            "const legacyInjection = promptInjectionPatterns.some((pattern) => pattern.test(rawText));\nconst promptInjectionDetected = legacyInjection || strong.detected;",
            1,
        )
    node["parameters"]["jsCode"] = code
    EXPORT.write_text(json.dumps(export, indent=2) + "\n", encoding="utf-8")
    print(f"updated {EXPORT.name} prompt_version={version}")


if __name__ == "__main__":
    main()