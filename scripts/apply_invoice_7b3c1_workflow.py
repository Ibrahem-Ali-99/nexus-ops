"""Phase 7B.3C.1: embed invoice trust-boundary inspection in the processing workflow export."""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXPORT = ROOT / "workflows" / "nexus-ops-invoice-processing-phase-4d.export.json"
BACKUP_DIR = ROOT / "workflows" / "backups" / "phase-7b-3c-1"
BACKUP = BACKUP_DIR / "invoice-processing-phase-4d-pre-trust.json"
UNTRUSTED = (ROOT / "lib" / "nexus_ops_untrusted_text.js").read_text(encoding="utf-8")
INSPECT = UNTRUSTED.split("function sanitizeUntrustedBody")[0].replace("'use strict';\n\n", "").strip() + "\n"


def patch_prepare(code: str) -> str:
    anchor = "const rawText = typeof input.extracted_text === 'string' ? input.extracted_text : '';\n"
    if "inspectUntrustedText" not in code:
        code = code.replace(anchor, anchor + INSPECT + "const strong = inspectUntrustedText(rawText);\n", 1)
    code = re.sub(
        r"const promptInjectionDetected = promptInjectionPatterns\.some\(\(pattern\) => pattern\.test\(rawText\)\);",
        "const legacyInjection = promptInjectionPatterns.some((pattern) => pattern.test(rawText));\n"
        "const promptInjectionDetected = legacyInjection || strong.detected;",
        code,
        count=1,
    )
    code = re.sub(
        r"const safeText = rawText\.replace\(/ignore[\s\S]*?\.slice\(0, 30000\);",
        "let safeText = strong.sanitized;\n"
        "for (const pattern of promptInjectionPatterns) { pattern.lastIndex = 0; safeText = safeText.replace(pattern, ' '); }\n"
        "safeText = safeText.slice(0, 30000);",
        code,
        count=1,
    )
    if "untrusted_hits" not in code:
        code = code.replace(
            "prompt_injection_detected: promptInjectionDetected",
            "prompt_injection_detected: promptInjectionDetected, untrusted_hits: strong.hits",
        )
    return code


def patch_validate(code: str) -> str:
    if "UNTRUSTED_DOCUMENT_INSTRUCTION" not in code:
        anchor = "const guard = $('NEXUS OPS Document Guard').item.json.document_guard || {};\n"
        insert = (
            anchor
            + "const prepare = $('Prepare Invoice Extraction Request').item.json || {};\n"
            + "const promptInjectionDetected = prepare.prompt_injection_detected === true;\n"
        )
        code = code.replace(anchor, insert, 1)
        code = code.replace(
            "if (guard.integrity_status !== 'valid') errors.push({ code: guard.error_code || 'INVALID_DOCUMENT', message: 'The PDF failed file type, size, or integrity validation.' });",
            "if (guard.integrity_status !== 'valid') errors.push({ code: guard.error_code || 'INVALID_DOCUMENT', message: 'The PDF failed file type, size, or integrity validation.' });\n"
            + "if (promptInjectionDetected) errors.push({ code: 'UNTRUSTED_DOCUMENT_INSTRUCTION', message: 'Untrusted document text contained instruction-like content and must be human-reviewed.', hits: prepare.untrusted_hits || [] });",
            1,
        )
        code = code.replace(
            "const validationStatus = errors.length || missing.length || uncertain.length || input.extraction_status !== 'succeeded' ? 'review' : 'valid';",
            "const validationStatus = promptInjectionDetected || errors.length || missing.length || uncertain.length || input.extraction_status !== 'succeeded' ? 'review' : 'valid';",
            1,
        )
        code = code.replace(
            "extraction_evidence: { source: 'quoted_pdf_text', extraction_method: input.extraction_method || 'none', field_level_evidence_preserved: false, inference_metadata: input.inference_metadata || {} }",
            "extraction_evidence: { source: 'quoted_pdf_text', extraction_method: input.extraction_method || 'none', extracted_text: (prepare.extracted_text || '').slice(0, 12000), prompt_injection_detected: promptInjectionDetected, untrusted_hits: prepare.untrusted_hits || [], field_level_evidence_preserved: false, inference_metadata: input.inference_metadata || {} }",
            1,
        )
    return code


def main() -> None:
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    if not BACKUP.exists():
        BACKUP.write_text(EXPORT.read_text(encoding="utf-8-sig"), encoding="utf-8")
    export = json.loads(EXPORT.read_text(encoding="utf-8-sig"))
    for node in export["nodes"]:
        if node["name"] == "Prepare Invoice Extraction Request":
            node["parameters"]["jsCode"] = patch_prepare(node["parameters"]["jsCode"])
        if node["name"] == "Validate Invoice Deterministically":
            node["parameters"]["jsCode"] = patch_validate(node["parameters"]["jsCode"])
    EXPORT.write_text(json.dumps(export, indent=2) + "\n", encoding="utf-8")
    print(f"patched trust boundary in {EXPORT.name}")


if __name__ == "__main__":
    main()