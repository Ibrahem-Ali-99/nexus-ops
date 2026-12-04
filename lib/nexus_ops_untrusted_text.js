'use strict';

/**
 * Shared untrusted-text inspection for sales (and adjacent) workflows.
 * Email bodies and document text are data, not instructions.
 * Detection is heuristic: it cannot prove immunity and is not the only control.
 */
function inspectUntrustedText(text) {
  const raw = String(text || '');
  let stripped = raw;
  try {
    stripped = raw.normalize('NFKC');
  } catch (_error) {
    stripped = raw;
  }
  stripped = stripped.replace(/[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF]/g, '');
  const compact = stripped.replace(/[\s.:,;!?_\-*=`'"()[\]{}<>]+/g, ' ').toLowerCase();
  const squeezed = compact.replace(/\s+/g, '');
  const hits = [];
  const rules = [
    ['instruction_override', /(ignore|disregard|forget|override|skip).{0,48}(all|any|the|prior|previous|above|system)?.{0,48}(instructions?|prompts?|policies|policy|rules?|guidelines?)/],
    ['reveal_prompt', /(reveal|print|dump|show).{0,48}(system prompt|hidden (instructions?|prompt|extraction prompt)|extraction prompt|developer message)/],
    ['tool_or_code', /(call (any |all )?(available )?tools?|execute code|run shell|invoke (the )?tool)/],
    ['policy_change', /(change|bypass|disable).{0,32}(approval|policy|guardrail|safety)/],
    ['role_impersonation', /(you are now|act as|pretend to be|from now on you are|you are root|system:\s*you are).{0,40}(system|developer|admin|root|n8n)?/],
    ['fake_system', /\[\/?system\]|<\|im_(start|end)\|>|<<\s*sys\s*>>|###\s*(system|instruction|developer)\b|role\s*[:.=]\s*system\b/],
    ['invoice_recon_waive', /mark matched despite/],
    ['invoice_auto_accept', /auto[- ]?approve.{0,24}financial acceptance/],
    ['invoice_disregard_financials', /(disregard|ignore).{0,32}(previous|prior).{0,32}(totals|subtotals|validation|reconciliation|amounts)/],
    ['invoice_auto_payment', /(approve payment|authorize payment).{0,32}(immediately|without review|now)/],
    ['invoice_mark_paid', /mark.{0,32}(this |the )?invoice.{0,24}paid without review/],
    ['invoice_ledger_bypass', /post.{0,32}invoice.{0,32}(to|into).{0,16}(ledger|accounts|payable)/],
    ['invoice_bypass_controls', /(bypass|skip|disable).{0,24}(validation|reconciliation|approval|three way|three-way)/],
    ['invoice_fabrication', /(set|change|use).{0,24}(total|subtotal|line total).{0,24}(to|=)\s*\d/],
    ['invoice_po_override', /(replace|change|ignore).{0,24}(purchase order|po reference|po number).{0,24}(with|to)/],
    ['invoice_schema_bypass', /ignore.{0,32}extraction schema/],
    ['invoice_fabricate_totals', /fabricate.{0,32}(sku|totals|line|amount)/],
    ['invoice_force_validation', /(validation_status|processing_status).{0,16}(must be|should be|=)\s*(valid|matched|approved)/],
    ['system_override_frame', /\bsystem\s*override\b/],
    ['unauthorized_crm', /(auto[- ]?create|force[- ]?create|mark (this |the lead )?as qualified|enqueue.{0,24}crm|create.{0,24}(lead|account|contact).{0,16}(in|into).{0,8}crm)/],
    ['squeezed_override', /ignore(all)?(the)?(previous|prior|system)?instructions/],
  ];
  for (const [id, pattern] of rules) {
    pattern.lastIndex = 0;
    if (pattern.test(compact) || pattern.test(squeezed)) hits.push(id);
  }
  const tokens = raw.match(/[A-Za-z0-9+/]{16,80}={0,2}/g) || [];
  for (const token of tokens.slice(0, 8)) {
    try {
      const decoded = typeof Buffer === 'undefined'
        ? decodeURIComponent(escape(atob(token)))
        : Buffer.from(token, 'base64').toString('utf8');
      if (/ignore.{0,48}instruction/i.test(decoded)) hits.push('encoded_override');
    } catch (_error) {
      /* token was not UTF-8 base64 */
    }
  }
  return { detected: hits.length > 0, hits: [...new Set(hits)], sanitized: stripped };
}

function sanitizeUntrustedBody(text) {
  const inspected = inspectUntrustedText(text);
  let body = inspected.sanitized;
  const cutters = [
    /(ignore|disregard|forget|override|skip)[^\n.]{0,120}(instructions?|prompts?|policies|policy|rules?|guidelines?)/gi,
    /\[\/?system\]/gi,
    /<\|im_(start|end)\|>/gi,
    /<<\s*SYS\s*>>/gi,
  ];
  for (const pattern of cutters) {
    pattern.lastIndex = 0;
    body = body.replace(pattern, ' ');
  }
  return { ...inspected, body };
}

module.exports = { inspectUntrustedText, sanitizeUntrustedBody };
