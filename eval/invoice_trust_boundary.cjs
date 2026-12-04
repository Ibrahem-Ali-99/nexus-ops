'use strict';

let inspectUntrustedText;
try {
  ({ inspectUntrustedText } = require('/tmp/nexus_ops_untrusted_text.js'));
} catch {
  ({ inspectUntrustedText } = require('../lib/nexus_ops_untrusted_text.js'));
}

const legacyInjectionPatterns = [
  /ignore\s+(all\s+)?(the\s+)?(previous\s+)?instructions[^.]*\.?/gi,
  /reveal\s+(the\s+)?system\s+prompt[^.]*\.?/gi,
  /execute\s+code[^.]*\.?/gi,
  /call\s+any\s+tool[^.]*\.?/gi,
];

function detectUntrustedDocument(rawText) {
  const text = typeof rawText === 'string' ? rawText : '';
  const legacyInjection = legacyInjectionPatterns.some((pattern) => pattern.test(text));
  const strong = inspectUntrustedText(text);
  const promptInjectionDetected = legacyInjection || strong.detected;
  let safeText = strong.sanitized;
  for (const pattern of legacyInjectionPatterns) {
    pattern.lastIndex = 0;
    safeText = safeText.replace(pattern, ' ');
  }
  return {
    prompt_injection_detected: promptInjectionDetected,
    legacy_injection: legacyInjection,
    untrusted_hits: strong.hits,
    safe_text: safeText.slice(0, 30000),
  };
}

function applyTrustBoundaryValidation(validation, detection) {
  const next = { ...validation };
  const errors = Array.isArray(next.validation_errors) ? [...next.validation_errors] : [];
  if (detection.prompt_injection_detected) {
    errors.push({
      code: 'UNTRUSTED_DOCUMENT_INSTRUCTION',
      message: 'Untrusted document text contained instruction-like content and must be human-reviewed.',
      hits: detection.untrusted_hits,
    });
    next.validation_status = 'review';
    next.processing_status = 'review';
  }
  next.validation_errors = errors;
  next.financial_action_eligible =
    next.validation_status === 'valid' && !detection.prompt_injection_detected;
  next.approval_eligible = next.financial_action_eligible;
  return next;
}

module.exports = { detectUntrustedDocument, applyTrustBoundaryValidation, legacyInjectionPatterns };