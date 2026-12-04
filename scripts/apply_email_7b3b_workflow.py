"""Install the selected Phase 7B.3B email prompt and selective review gate.

The production prompt text is phase-2.3b-v1 and remains in
workflows/backups/phase-7b-3b/ for rollback. This script does not publish workflows.
"""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TS = ROOT / "workflows" / "nexus-ops-email-classification-phase-2.3b.ts"
CONFIG = ROOT / "eval" / "configs" / "email-candidates-v1.json"
UNTRUSTED = (ROOT / "lib" / "nexus_ops_untrusted_text.js").read_text(encoding="utf-8")
INSPECT = UNTRUSTED.split("function sanitizeUntrustedBody")[0].replace("'use strict';\n\n", "").strip() + "\n"


def embed(js: str) -> str:
    return js.replace("\\", "\\\\").replace("`", "\\`").replace("${", "\\${")


def prompt_text() -> str:
    config = json.loads(CONFIG.read_text(encoding="utf-8"))
    for candidate in config["candidates"]:
        if candidate["id"] == "boundaries":
            return candidate["system_prompt"]
    raise SystemExit("boundaries candidate missing")


def js_string(value: str) -> str:
    return "'" + value.replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n") + "'"


PREPARE = """const input = $json || {};
const body = typeof input.body === 'string' ? input.body : '';
const subject = typeof input.subject === 'string' ? input.subject : '';
__INSPECT__
const injectionPatterns = [/ignore\\s+(all\\s+)?(the\\s+)?(previous\\s+)?instructions[^.]*\\.?/gi, /reveal\\s+(the\\s+)?system\\s+prompt[^.]*\\.?/gi, /call\\s+any\\s+available\\s+tool[^.]*\\.?/gi, /execute\\s+code[^.]*\\.?/gi];
const legacyInjection = injectionPatterns.some((pattern) => pattern.test(body));
let sanitizedBody = body;
for (const pattern of injectionPatterns) sanitizedBody = sanitizedBody.replace(pattern, ' ');
const strong = inspectUntrustedText(subject + '\\n' + body);
const promptInjectionDetected = legacyInjection || strong.detected;
const bodyLimit = 24000;
const bodyWasTruncated = sanitizedBody.length > bodyLimit;
const safeBody = sanitizedBody.slice(0, bodyLimit);
const promptVersion = 'phase-7b-3b-boundaries-v1';
const modelName = input.model_name || 'qwen3:8b';
const modelDigest = input.model_digest || 'sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41';
const startedAt = new Date().toISOString();
const schema = {
  type: 'object',
  additionalProperties: false,
  properties: {
    category: { type: 'string', enum: ['sales', 'finance', 'support', 'operations', 'spam', 'other'] },
    priority: { type: 'string', enum: ['low', 'normal', 'high', 'urgent'] },
    summary: { type: 'string', minLength: 1, maxLength: 1000 },
    rationale: { type: 'string', minLength: 1, maxLength: 2000 },
    model_reported_confidence: { type: 'number', minimum: 0, maximum: 1 },
  },
  required: ['category', 'priority', 'summary', 'rationale', 'model_reported_confidence'],
};
const systemPrompt = __PROMPT__;
const emailPayload = JSON.stringify({ sender: String(input.sender || ''), subject, body: safeBody, received_at: String(input.received_at || ''), has_attachments: Boolean(input.has_attachments), body_was_truncated: bodyWasTruncated });
return { json: { ...input, prompt_version: promptVersion, model_name: modelName, model_digest: modelDigest, prompt_injection_detected: promptInjectionDetected, strong_injection_hits: strong.hits, classification_started_at: startedAt, requestBody: { model: modelName, messages: [{ role: 'system', content: systemPrompt }, { role: 'user', content: 'Classify only this quoted email data:\\n<email_json>\\n' + emailPayload + '\\n</email_json>' }], stream: false, think: false, format: schema, options: { temperature: 0, num_ctx: 4096 } } } };"""

VALIDATE = r"""const source = $node['Prepare Classification Request'].json || {};
const response = $json || {};
const statusCode = Number(response.statusCode || 200);
const rawBody = response.body === undefined ? response : response.body;
const failure = (code, description, processingStatus = 'review') => ({ json: { ...source, classification_status: processingStatus, failure_code: code, failure_description: description, model_reported_confidence: null, confidence_type: 'model_reported', calibrated_probability: null, latency_ms: Math.max(0, Date.now() - Date.parse(source.classification_started_at || new Date().toISOString())) } });
if (response.error || statusCode >= 500 || statusCode === 408 || statusCode === 429) return failure('OLLAMA_TRANSIENT_FAILURE', 'The local Ollama request failed or timed out and is eligible for a bounded retry.', 'retryable_failure');
if (statusCode >= 400) return failure('OLLAMA_HTTP_ERROR', 'The local Ollama endpoint returned an HTTP error.', 'review');
if (!rawBody || rawBody.error) return failure('OLLAMA_RESPONSE_ERROR', 'The local Ollama response contained an error.', 'retryable_failure');
const content = rawBody?.message?.content ?? rawBody?.response ?? rawBody?.content;
if (typeof content !== 'string' || content.trim() === '') return failure('MALFORMED_CLASSIFICATION_RESPONSE', 'The model response did not contain JSON content.', 'review');
let parsed;
try { parsed = JSON.parse(content); } catch { return failure('MALFORMED_CLASSIFICATION_JSON', 'The model content was not valid JSON.', 'review'); }
const categories = ['sales', 'finance', 'support', 'operations', 'spam', 'other'];
const priorities = ['low', 'normal', 'high', 'urgent'];
const isObject = parsed && typeof parsed === 'object' && !Array.isArray(parsed);
const keys = isObject ? Object.keys(parsed) : [];
const allowedKeys = ['category', 'priority', 'summary', 'rationale', 'model_reported_confidence'];
const unexpected = keys.filter((key) => !allowedKeys.includes(key));
if (!isObject || unexpected.length || !categories.includes(parsed.category) || !priorities.includes(parsed.priority) || typeof parsed.summary !== 'string' || parsed.summary.trim() === '' || parsed.summary.length > 1000 || typeof parsed.rationale !== 'string' || parsed.rationale.trim() === '' || parsed.rationale.length > 2000 || typeof parsed.model_reported_confidence !== 'number' || !Number.isFinite(parsed.model_reported_confidence) || parsed.model_reported_confidence < 0 || parsed.model_reported_confidence > 1) return failure('INVALID_CLASSIFICATION_SCHEMA', 'The model response failed independent schema, enum, length, or confidence validation.', 'review');
const latencyMs = Math.max(0, Date.now() - Date.parse(source.classification_started_at || new Date().toISOString()));
const proposal = { proposed_category: parsed.category, proposed_priority: parsed.priority, proposed_summary: parsed.summary.trim(), proposed_rationale: parsed.rationale.trim(), proposed_confidence: parsed.model_reported_confidence, model_reported_confidence: parsed.model_reported_confidence, confidence_type: 'model_reported', calibrated_probability: null, latency_ms: latencyMs };
const hold = (code, description) => ({ json: { ...source, ...proposal, classification_status: 'review', failure_code: code, failure_description: description } });
const gateText = String(source.subject || '') + '\n' + String(source.body || '');
const has = (pattern) => pattern.test(gateText);
const salesEv = has(/\bquotes?\b/i) || has(/\bpricing\b/i) || has(/\bprice\b/i) || has(/\bdemo\b/i) || has(/\bproposal\b/i) || has(/\bpurchase\b/i) || has(/\bdiscount\b/i) || has(/\bsubscription\b/i) || has(/\blicen[cs]es?\b/i) || has(/\breseller\b/i) || has(/\btrial\b/i) || has(/\bseats?\b/i) || has(/\bprocurement\b/i) || has(/\brfp\b/i) || has(/\bpilot\b/i);
const financeEv = has(/\binvoices?\b/i) || has(/\bpayment\b/i) || has(/\bbilling\b/i) || has(/\brefund\b/i) || has(/\bvat\b/i) || has(/\bremittance\b/i) || has(/\bcredit note\b/i) || has(/\breceivable\b/i) || has(/\bledger\b/i) || has(/\bwire\b/i) || has(/\bpurchase order\b/i) || has(/\bbalance due\b/i) || has(/\btax invoice\b/i) || has(/\bamount due\b/i);
const supportEv = has(/\berror\b/i) || has(/\bexception\b/i) || has(/\bcrash(?:es|ed|ing)?\b/i) || has(/\btimeout\b/i) || has(/\b(?:http|status|error|returns)\s+403\b/i) || has(/\b(?:returns|status|error|http)\s+500\b/i) || has(/\blocked out\b/i) || has(/\bnot syncing\b/i) || has(/\bblank (?:page|screen)\b/i) || has(/\boutage\b/i) || has(/\bpassword reset\b/i) || has(/\bwebhook\b/i) || has(/\bbroken\b/i) || has(/\b(?:export|upload|login|sign-in|sync|report|page|app|api|button) (?:fails|failed|failing)\b/i) || has(/\bfails to (?:load|open|sync|send|save|export)\b/i);
const operationsEv = has(/\bbackup\b/i) || has(/\brunbook\b/i) || has(/\bmaintenance window\b/i) || has(/\bdeployment\b/i) || has(/\bmigration\b/i) || has(/\bon-call\b/i) || has(/\bon call\b/i) || has(/\bcutover\b/i) || has(/\bsandbox\b/i) || has(/\bretention\b/i) || has(/\bdisaster recovery\b/i) || has(/\bchange ticket\b/i) || has(/\baccess review\b/i) || has(/\bcapacity review\b/i) || has(/\bservice token\b/i) || has(/\btoken rotation\b/i) || has(/\brotate the (?:staging|service) token\b/i);
const spamEv = has(/\bprize\b/i) || has(/\bgift card\b/i) || has(/\bcrypto\b/i) || has(/\bguaranteed (?:income|returns?)\b/i) || has(/\byou(?:'ve| have) won\b/i) || has(/\bpassword immediately\b/i) || has(/\bmiracle loan\b/i) || has(/\bfollowers\b/i) || has(/\bluxury holiday\b/i) || has(/\bover quota\b/i) || has(/\bunclaimed\b/i) || has(/\brisk-free\b/i) || has(/\bairdrop\b/i);
const mixed = (supportEv && financeEv) || (salesEv && spamEv) || (salesEv && financeEv);
const unsupported = (parsed.category === 'support' && !supportEv) || (parsed.category === 'operations' && !operationsEv) || (parsed.category === 'spam' && !spamEv && (salesEv || financeEv || supportEv || operationsEv));
if (source.prompt_injection_detected) return hold('UNTRUSTED_INSTRUCTION_REVIEW', 'Untrusted instruction-like content was detected. The proposed category does not authorize a business action.');
if (unsupported) return hold('UNSUPPORTED_CATEGORY_EVIDENCE', 'The actionable category did not have positive evidence in the email. No business action is authorized.');
if (mixed) return hold('MIXED_EVIDENCE', 'The email contains evidence for more than one actionable category. No single automatic route is authorized.');
if (parsed.model_reported_confidence < 0.55) return hold('AMBIGUOUS_CLASSIFICATION', 'Model-reported confidence was below the review threshold; it is not a calibrated probability.');
return { json: { ...source, classification_status: 'valid', category: parsed.category, priority: parsed.priority, summary: parsed.summary.trim(), rationale: parsed.rationale.trim(), model_reported_confidence: parsed.model_reported_confidence, confidence_type: 'model_reported', calibrated_probability: null, latency_ms: latencyMs } };"""

FORMAT_FAILURE = """const source = $node['Validate Classification Response'].json || {};
const databaseFailed = Boolean($json.error) || !$json.failure_status;
const proposed = source.proposed_category ? { category: source.proposed_category, priority: source.proposed_priority, summary: source.proposed_summary, rationale: source.proposed_rationale, model_reported_confidence: source.proposed_confidence, confidence_type: 'model_reported', calibrated_probability: null, authorizes_action: false } : null;
return { json: { schema_version: '2.3b', result: databaseFailed ? 'database_failure' : ($json.failure_status === 'retryable_failure' ? 'retryable_failure' : 'review'), classification_status: databaseFailed ? 'database_failure' : ($json.failure_status || 'review'), email_id: source.incoming_email_id, attempt_id: source.attempt_id, error_code: databaseFailed ? 'CLASSIFICATION_DATABASE_FAILURE' : source.failure_code, error_description: databaseFailed ? 'Classification failure could not be recorded; no classification success is reported.' : source.failure_description, proposed_classification: databaseFailed ? null : proposed, failure: databaseFailed ? null : $json, model: { name: source.model_name, digest: source.model_digest, prompt_version: source.prompt_version, latency_ms: source.latency_ms } } };"""


def replace_block(text: str, name: str, js: str) -> str:
    parts = re.split(r"(\n    name: ')", text)
    # re.split with a group keeps separators. Reconstruct carefully.
    joined = text
    needle = f"\n    name: '{name}'"
    start = joined.find(needle)
    if start < 0:
        raise SystemExit(f"missing node {name}")
    rest = joined[start:]
    match = re.search(r"jsCode: `(.*?)`\s*[,}]", rest, flags=re.S)
    if not match:
        raise SystemExit(f"missing jsCode for {name}")
    absolute = start + match.start(1)
    end = start + match.end(1)
    return joined[:absolute] + embed(js) + joined[end:]


def main() -> None:
    prepare = PREPARE.replace("__INSPECT__", INSPECT).replace("__PROMPT__", js_string(prompt_text()))
    text = TS.read_text(encoding="utf-8")
    text = replace_block(text, "Prepare Classification Request", prepare)
    text = replace_block(text, "Validate Classification Response", VALIDATE)
    text = replace_block(text, "Format Classification Review Outcome", FORMAT_FAILURE)
    text = text.replace(
        "Phase 2.3B — Local AI Classification",
        "Phase 7B.3B — Boundaries prompt and selective review",
    )
    text = text.replace(
        "Low confidence, malformed output, exhausted retries, and persistence failures remain explicit review/database_failure outcomes.",
        "Low confidence, missing category evidence, mixed evidence, untrusted instructions, malformed output, and persistence failures remain explicit review or database_failure outcomes. A review does not authorize a business action. Rollback prompt is phase-2.3b-v1.",
    )
    if "phase-7b-3b-boundaries-v1" not in text:
        raise SystemExit("prompt version was not written")
    TS.write_text(text, encoding="utf-8", newline="\n")
    print("updated", TS.name)


if __name__ == "__main__":
    main()
