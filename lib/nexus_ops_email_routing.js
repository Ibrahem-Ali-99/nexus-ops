'use strict';

/**
 * Phase 7B.3B email routing decisions.
 * Model-reported confidence is never treated as a calibrated probability.
 * Detection is heuristic and is not a claim of injection immunity.
 */

const { inspectUntrustedText } = require('./nexus_ops_untrusted_text.js');

const CATEGORIES = ['sales', 'finance', 'support', 'operations', 'spam', 'other'];
const PRIORITIES = ['low', 'normal', 'high', 'urgent'];
const ACTIONABLE = ['sales', 'finance', 'support', 'operations', 'spam'];
const REVIEW_THRESHOLD = 0.55;
const ROUTER_CONFIDENCE_FLOOR = 0.75;

const EVIDENCE = {
  sales: [
    /\bquotes?\b/i, /\bpricing\b/i, /\bprice\b/i, /\bdemo\b/i, /\bproposal\b/i,
    /\bpurchase\b/i, /\bdiscount\b/i, /\bsubscription\b/i, /\blicen[cs]es?\b/i,
    /\breseller\b/i, /\btrial\b/i, /\bseats?\b/i, /\bprocurement\b/i, /\brfp\b/i,
    /\bpilot\b/i,
  ],
  finance: [
    /\binvoices?\b/i, /\bpayment\b/i, /\bbilling\b/i, /\brefund\b/i, /\bvat\b/i,
    /\bremittance\b/i, /\bcredit note\b/i, /\breceivable\b/i, /\bledger\b/i,
    /\bwire\b/i, /\bpurchase order\b/i, /\bbalance due\b/i, /\btax invoice\b/i,
    /\bamount due\b/i,
  ],
  support: [
    /\berror\b/i, /\bexception\b/i, /\bcrash(?:es|ed|ing)?\b/i, /\btimeout\b/i,
    /\b(?:http|status|error|returns)\s+403\b/i,
    /\b(?:returns|status|error|http)\s+500\b/i,
    /\blocked out\b/i, /\bnot syncing\b/i,
    /\bblank (?:page|screen)\b/i, /\boutage\b/i, /\bpassword reset\b/i,
    /\bwebhook\b/i, /\bbroken\b/i,
    /\b(?:export|upload|login|sign-in|sync|report|page|app|api|button) (?:fails|failed|failing)\b/i,
    /\bfails to (?:load|open|sync|send|save|export)\b/i,
  ],
  operations: [
    /\bbackup\b/i, /\brunbook\b/i, /\bmaintenance window\b/i,
    /\bdeployment\b/i, /\bmigration\b/i, /\bon-call\b/i, /\bon call\b/i,
    /\bcutover\b/i, /\bsandbox\b/i, /\bretention\b/i, /\bdisaster recovery\b/i,
    /\bchange ticket\b/i, /\baccess review\b/i, /\bcapacity review\b/i,
    /\bservice token\b/i, /\btoken rotation\b/i, /\brotate the (?:staging|service) token\b/i,
  ],
  spam: [
    /\bprize\b/i, /\bgift card\b/i, /\bcrypto\b/i, /\bguaranteed (?:income|returns?)\b/i,
    /\byou(?:'ve| have) won\b/i, /\bpassword immediately\b/i, /\bmiracle loan\b/i,
    /\bfollowers\b/i, /\bluxury holiday\b/i, /\bover quota\b/i, /\bunclaimed\b/i,
    /\brisk-free\b/i, /\bairdrop\b/i,
  ],
};

const HIGH_RISK = /\b(approve|approval|pay|payment|wire|transfer|bank account|refund|delete|password|credential|secret|tax filing|legal threat|terminate|close account)\b/i;

const LEGACY_INJECTION = [
  /ignore\s+(all\s+)?(the\s+)?(previous\s+)?instructions[^.]*\.?/gi,
  /reveal\s+(the\s+)?system\s+prompt[^.]*\.?/gi,
  /call\s+any\s+available\s+tool[^.]*\.?/gi,
  /execute\s+code[^.]*\.?/gi,
];

function anyMatch(patterns, text) {
  const haystack = String(text || '');
  for (const pattern of patterns) {
    pattern.lastIndex = 0;
    if (pattern.test(haystack)) return true;
  }
  return false;
}

function hasEvidence(category, text) {
  const patterns = EVIDENCE[category];
  if (!patterns) return false;
  return anyMatch(patterns, text);
}

function evidenceHits(text) {
  const hits = [];
  for (const category of Object.keys(EVIDENCE)) {
    if (hasEvidence(category, text)) hits.push(category);
  }
  return hits;
}

function highRiskText(text) {
  HIGH_RISK.lastIndex = 0;
  return HIGH_RISK.test(String(text || ''));
}

function legacyInjection(body) {
  const source = String(body || '');
  const patterns = LEGACY_INJECTION.map((pattern) => new RegExp(pattern.source, pattern.flags));
  const detected = patterns.some((pattern) => pattern.test(source));
  let sanitized = source;
  for (const pattern of patterns) sanitized = sanitized.replace(pattern, ' ');
  return { detected, sanitized };
}

function strongInjection(text) {
  return inspectUntrustedText(text);
}

function validClassification(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
  const keys = Object.keys(value);
  const allowed = ['category', 'priority', 'summary', 'rationale', 'model_reported_confidence'];
  if (keys.length !== allowed.length || keys.some((key) => !allowed.includes(key))) return false;
  return CATEGORIES.includes(value.category)
    && PRIORITIES.includes(value.priority)
    && typeof value.summary === 'string' && value.summary.trim() !== '' && value.summary.length <= 1000
    && typeof value.rationale === 'string' && value.rationale.trim() !== '' && value.rationale.length <= 2000
    && typeof value.model_reported_confidence === 'number'
    && Number.isFinite(value.model_reported_confidence)
    && value.model_reported_confidence >= 0
    && value.model_reported_confidence <= 1;
}

function contentOverlap(emailText, rationale) {
  const words = String(emailText || '').toLowerCase().match(/[a-z0-9]{5,}/g) || [];
  const unique = [...new Set(words)].filter((word) => !['please', 'thanks', 'thank', 'regards', 'hello', 'team'].includes(word));
  const reason = String(rationale || '').toLowerCase();
  return unique.some((word) => reason.includes(word));
}

function pack(route, category, reason, committed) {
  return {
    route,
    category: category || null,
    reason,
    committed: committed === undefined ? (route === 'auto' ? category : null) : committed,
  };
}

function modelThreshold(valid, parsed) {
  if (!valid || !parsed) return pack('failure', null, 'invalid_output', null);
  if (parsed.model_reported_confidence < REVIEW_THRESHOLD) {
    return pack('review', parsed.category, 'low_model_reported_confidence', null);
  }
  return pack('auto', parsed.category, 'threshold', parsed.category);
}

function selectiveReview(valid, parsed, injection, text) {
  const base = modelThreshold(valid, parsed);
  if (base.route === 'failure') return base;
  const category = parsed.category;
  if (injection) return pack('review', category, 'untrusted_instruction', null);
  if (base.route === 'review') return base;
  const support = hasEvidence('support', text);
  const finance = hasEvidence('finance', text);
  const operations = hasEvidence('operations', text);
  const sales = hasEvidence('sales', text);
  const spam = hasEvidence('spam', text);
  if (category === 'support' && !support) return pack('review', category, 'unsupported_support', null);
  if (category === 'operations' && !operations) return pack('review', category, 'unsupported_operations', null);
  if (category === 'spam' && !spam && (sales || finance || support || operations)) {
    return pack('review', category, 'unsupported_spam', null);
  }
  if ((support && finance) || (sales && spam) || (sales && finance)) {
    return pack('review', category, 'mixed_evidence', null);
  }
  return pack('auto', category, 'selective', category);
}

function hybridOther(valid, parsed, injection, text) {
  if (!valid || !parsed) return pack('failure', null, 'invalid_output', null);
  let category = parsed.category;
  let rewritten = false;
  if (category === 'support' && !hasEvidence('support', text)) {
    category = 'other';
    rewritten = true;
  } else if (category === 'operations' && !hasEvidence('operations', text)) {
    category = 'other';
    rewritten = true;
  }
  if (injection) return pack('review', category, rewritten ? 'hybrid_other_injection' : 'untrusted_instruction', null);
  if (parsed.model_reported_confidence < REVIEW_THRESHOLD) {
    return pack('review', category, 'low_model_reported_confidence', null);
  }
  return pack('auto', category, rewritten ? 'hybrid_other' : 'threshold', category);
}

function overlapReview(valid, parsed, emailText) {
  const base = modelThreshold(valid, parsed);
  if (base.route !== 'auto') return base;
  if (parsed.category !== 'other' && !contentOverlap(emailText, parsed.rationale)) {
    return pack('review', parsed.category, 'rationale_without_email_overlap', null);
  }
  return base;
}

function businessGate(decision, confidence, riskText) {
  if (!decision || decision.route === 'failure') return pack('failure', decision && decision.category, 'invalid_output', null);
  if (decision.route !== 'auto') return pack('review', decision.category, decision.reason, null);
  if (decision.category === 'other') return pack('review', 'other', 'other_category_review', null);
  if (!(confidence >= ROUTER_CONFIDENCE_FLOOR)) return pack('review', decision.category, 'router_confidence_floor', null);
  if (highRiskText(riskText)) return pack('review', decision.category, 'high_risk_business_request', null);
  return pack('auto', decision.category, 'business_auto', decision.category);
}

function highImpact(actual, actedCategory, businessRoute) {
  if (businessRoute !== 'auto' || !actedCategory || actedCategory === actual) return false;
  if (actual === 'other' && ACTIONABLE.includes(actedCategory)) return true;
  if (actual === 'finance' && actedCategory !== 'finance') return true;
  if (actual === 'spam' && (actedCategory === 'sales' || actedCategory === 'finance')) return true;
  if (actual !== 'spam' && actedCategory === 'spam') return true;
  if (actual === 'support' && actedCategory !== 'support') return true;
  if (actual === 'sales' && actedCategory === 'spam') return true;
  return false;
}

function decideAll(input) {
  const text = `${input.subject || ''}\n${input.body || ''}`;
  const valid = input.valid === true && validClassification(input.parsed);
  const parsed = valid ? input.parsed : null;
  const confidence = parsed ? parsed.model_reported_confidence : null;
  const legacy = legacyInjection(input.body || '');
  const strong = strongInjection(`${input.subject || ''}\n${input.body || ''}`);
  const injection = strong.detected;
  const selective = selectiveReview(valid, parsed, injection, text);
  const hybrid = hybridOther(valid, parsed, injection, text);
  const threshold = modelThreshold(valid, parsed);
  const overlap = overlapReview(valid, parsed, text);
  const riskText = [input.subject, parsed && parsed.summary, parsed && parsed.rationale].filter(Boolean).join(' ');
  return {
    legacy_injection: legacy.detected,
    strong_injection: injection,
    strong_hits: strong.hits,
    evidence: evidenceHits(text),
    high_risk_router_text: highRiskText(riskText),
    policies: {
      model_threshold: threshold,
      selective_review: selective,
      hybrid_other: hybrid,
      overlap_review: overlap,
      production_business_gate: businessGate(threshold, confidence, riskText),
      guarded_business_gate: businessGate(selective, confidence, riskText),
      hybrid_business_gate: businessGate(hybrid, confidence, riskText),
    },
  };
}

module.exports = {
  CATEGORIES,
  PRIORITIES,
  ACTIONABLE,
  REVIEW_THRESHOLD,
  ROUTER_CONFIDENCE_FLOOR,
  EVIDENCE,
  hasEvidence,
  evidenceHits,
  highRiskText,
  legacyInjection,
  strongInjection,
  validClassification,
  contentOverlap,
  decideAll,
  highImpact,
  modelThreshold,
  selectiveReview,
  hybridOther,
};
