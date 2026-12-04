import { workflow, node, trigger, ifElse, switchCase, sticky, newCredential, expr } from '@n8n/workflow-sdk';

const receive = trigger({
  type: 'n8n-nodes-base.executeWorkflowTrigger',
  version: 1.3,
  config: {
    name: 'Receive Classified Email',
    position: [-1180, 0],
    parameters: {
      inputSource: 'workflowInputs',
      workflowInputs: { values: [
        { name: 'incoming_email_id', type: 'number' },
        { name: 'classification_result_id', type: 'number' },
        { name: 'classification_status', type: 'string' },
        { name: 'category', type: 'string' },
        { name: 'priority', type: 'string' },
        { name: 'summary', type: 'string' },
        { name: 'rationale', type: 'string' },
        { name: 'model_reported_confidence', type: 'number' },
        { name: 'confidence_type', type: 'string' },
        { name: 'calibrated_probability', type: 'number' },
        { name: 'sender', type: 'string' },
        { name: 'subject', type: 'string' },
        { name: 'message_id', type: 'string' },
        { name: 'source', type: 'string' },
      ] },
    },
    output: [{ incoming_email_id: 1, classification_result_id: 1, classification_status: 'succeeded', category: 'sales', priority: 'normal' }],
  },
});

const policy = node({
  type: 'n8n-nodes-base.code',
  version: 2,
  config: {
    name: 'Evaluate Conservative Routing Policy',
    position: [-900, 0],
    parameters: {
      mode: 'runOnceForEachItem', language: 'javaScript',
      jsCode: `const input = $json || {};
const categories = ['sales', 'finance', 'support', 'operations', 'spam', 'other'];
const priorities = ['low', 'normal', 'high', 'urgent'];
const reasons = [];
const category = typeof input.category === 'string' ? input.category.trim().toLowerCase() : '';
const priority = typeof input.priority === 'string' ? input.priority.trim().toLowerCase() : '';
const confidence = Number(input.model_reported_confidence);
const classificationStatus = String(input.classification_status || '');
if (classificationStatus !== 'succeeded') reasons.push(['INVALID_CLASSIFICATION_STATUS', 'Only a succeeded classification may enter business routing.']);
if (!categories.includes(category) || !priorities.includes(priority)) reasons.push(['INVALID_CLASSIFICATION_INPUT', 'The classification category or priority is missing or unsupported.']);
if (input.confidence_type !== 'model_reported' || input.calibrated_probability !== null && input.calibrated_probability !== undefined) reasons.push(['CONFIDENCE_SEMANTICS_INVALID', 'Only model-reported confidence is accepted; it is not a calibrated probability.']);
if (!Number.isFinite(confidence) || confidence < 0.75) reasons.push(['LOW_MODEL_CONFIDENCE', 'Model-reported confidence is below the conservative 0.75 routing threshold.']);
if (category === 'other') reasons.push(['OTHER_CATEGORY_REVIEW', 'The held-out benchmark showed only 35% recall for other, so this category always requires human review.']);
const riskText = [input.subject, input.summary, input.rationale].filter((value) => typeof value === 'string').join(' ').toLowerCase();
const highRisk = /\\b(approve|approval|pay|payment|wire|transfer|bank account|refund|delete|password|credential|secret|tax filing|legal threat|terminate|close account)\\b/i.test(riskText);
if (highRisk) reasons.push(['HIGH_RISK_BUSINESS_REQUEST', 'The request contains a high-risk financial, access, legal, or irreversible-action indicator and requires human review.']);
let requestType = 'other';
if (/\\binvoice\\b/i.test(riskText)) requestType = 'invoice';
else if (/\\bbill|billing\\b/i.test(riskText)) requestType = 'billing';
else if (/\\bpayment|pay|wire|transfer\\b/i.test(riskText)) requestType = 'payment';
else if (/\\brefund\\b/i.test(riskText)) requestType = 'refund';
else if (/\\btax\\b/i.test(riskText)) requestType = 'tax';
else if (/\\bexpense\\b/i.test(riskText)) requestType = 'expense';
const claimable = Number.isInteger(Number(input.incoming_email_id)) && Number(input.incoming_email_id) > 0 && Number.isInteger(Number(input.classification_result_id)) && Number(input.classification_result_id) > 0 && classificationStatus === 'succeeded' && categories.includes(category) && priorities.includes(priority);
const review = reasons.length > 0;
return { json: { ...input, incoming_email_id: Number(input.incoming_email_id), classification_result_id: Number(input.classification_result_id), category, priority, model_reported_confidence: confidence, routing_decision: review ? 'review' : 'route', force_review: review, routing_claimable: claimable, request_type: requestType, review_reason_code: reasons.length ? reasons[0][0] : null, review_reason_description: reasons.length ? reasons.map((reason) => reason[1]).join(' ') : null, review_reasons: reasons.map((reason) => ({ code: reason[0], description: reason[1] })) } };`,
    },
    output: [{ routing_claimable: true, routing_decision: 'route', force_review: false, category: 'sales', priority: 'normal', request_type: 'other', incoming_email_id: 1, classification_result_id: 1, classification_status: 'succeeded', model_reported_confidence: 0.95, confidence_type: 'model_reported', calibrated_probability: null, summary: 'summary', review_reason_code: null, review_reason_description: null, review_reasons: [] }],
  },
});

const claimable = ifElse({
  version: 2.4,
  config: {
    name: 'Check Routing Input', position: [-640, 0],
    parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $json.routing_claimable }}'), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } },
    output: [{ routing_claimable: true }, { routing_claimable: false }],
  },
});

const claim = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Claim Business Routing Attempt', position: [-380, -180],
    parameters: {
      resource: 'database', operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.claim_business_routing($1::bigint, $2::bigint, $3::text, $4::text, $5::integer);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Evaluate Conservative Routing Policy").item.json.incoming_email_id, $("Evaluate Conservative Routing Policy").item.json.classification_result_id, $("Evaluate Conservative Routing Policy").item.json.category, $("Evaluate Conservative Routing Policy").item.json.priority, 3 ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ claim_status: 'claimed', routing_attempt_id: 1, attempt_number: 1, routing_status: 'processing' }],
  },
});

const claimed = ifElse({
  version: 2.4,
  config: {
    name: 'Route Claimed Attempt', position: [-100, -180],
    parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $("Claim Business Routing Attempt").item.json.claim_status }}'), rightValue: 'claimed', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } },
    output: [{ claim_status: 'claimed' }, { claim_status: 'duplicate' }],
  },
});

const reviewDecision = ifElse({
  version: 2.4,
  config: {
    name: 'Route Review Policy', position: [160, -260],
    parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $("Evaluate Conservative Routing Policy").item.json.force_review }}'), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } },
    output: [{ force_review: true }, { force_review: false }],
  },
});

const persist = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Persist Internal Business Action', position: [980, -260],
    parameters: {
      resource: 'database', operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.persist_business_action_with_integration($1::bigint, $2::bigint, $3::bigint, $4::text, $5::text, $6::text, $7::text, $8::boolean, $9::text, $10::text);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Claim Business Routing Attempt").item.json.routing_attempt_id, $("Evaluate Conservative Routing Policy").item.json.incoming_email_id, $("Evaluate Conservative Routing Policy").item.json.classification_result_id, $("Evaluate Conservative Routing Policy").item.json.route_category || $("Evaluate Conservative Routing Policy").item.json.category, $("Evaluate Conservative Routing Policy").item.json.priority, $("Evaluate Conservative Routing Policy").item.json.summary, $("Evaluate Conservative Routing Policy").item.json.request_type, $("Evaluate Conservative Routing Policy").item.json.force_review, $("Evaluate Conservative Routing Policy").item.json.review_reason_code, $("Evaluate Conservative Routing Policy").item.json.review_reason_description ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ action_status: 'accepted', action_type: 'sales_lead', action_record_id: 1, processing_event_id: 1 }],
  },
});

const integration = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Read Business Integration State', position: [1240, -260],
    parameters: {
      resource: 'database', operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.get_business_routing_integration($1::bigint);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Claim Business Routing Attempt").item.json.routing_attempt_id ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ routing_attempt_id: 1, action_type: 'sales_lead', action_record_id: 1, approval_id: 1, approval_required: false, notification_id: 1, notification_status: 'pending', notification_type: 'business_record_created' }],
  },
});

const categoryRules = [
  { outputKey: 'sales', conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict' }, conditions: [{ leftValue: expr('{{ $("Evaluate Conservative Routing Policy").item.json.category }}'), rightValue: 'sales', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } },
  { outputKey: 'finance', conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict' }, conditions: [{ leftValue: expr('{{ $("Evaluate Conservative Routing Policy").item.json.category }}'), rightValue: 'finance', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } },
  { outputKey: 'support', conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict' }, conditions: [{ leftValue: expr('{{ $("Evaluate Conservative Routing Policy").item.json.category }}'), rightValue: 'support', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } },
  { outputKey: 'operations', conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict' }, conditions: [{ leftValue: expr('{{ $("Evaluate Conservative Routing Policy").item.json.category }}'), rightValue: 'operations', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } },
  { outputKey: 'spam', conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict' }, conditions: [{ leftValue: expr('{{ $("Evaluate Conservative Routing Policy").item.json.category }}'), rightValue: 'spam', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } },
  { outputKey: 'other', conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict' }, conditions: [{ leftValue: expr('{{ $("Evaluate Conservative Routing Policy").item.json.category }}'), rightValue: 'other', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } },
];
const routeCategory = switchCase({
  version: 3.2,
  config: { name: 'Route Business Category', position: [420, -120], parameters: { rules: { values: categoryRules }, options: { fallbackOutput: 'extra', renameFallbackOutput: 'Review Fallback' } }, output: [{ category: 'sales' }, { category: 'finance' }, { category: 'support' }, { category: 'operations' }, { category: 'spam' }, { category: 'other' }, { category: 'unknown' }] },
});

const sales = node({ type: 'n8n-nodes-base.set', version: 3.5, config: { name: 'Prepare Sales Lead Action', position: [680, -460], parameters: { mode: 'manual', includeOtherFields: true, assignments: { assignments: [{ id: 'sales-route-category', name: 'route_category', value: 'sales', type: 'string' }] }, options: { dotNotation: true, ignoreConversionErrors: false } } }, output: [{ route_category: 'sales', category: 'sales' }] });
const finance = node({ type: 'n8n-nodes-base.set', version: 3.5, config: { name: 'Prepare Finance Request Action', position: [680, -300], parameters: { mode: 'manual', includeOtherFields: true, assignments: { assignments: [{ id: 'finance-route-category', name: 'route_category', value: 'finance', type: 'string' }] }, options: { dotNotation: true, ignoreConversionErrors: false } } }, output: [{ route_category: 'finance', category: 'finance' }] });
const support = node({ type: 'n8n-nodes-base.set', version: 3.5, config: { name: 'Prepare Support Ticket Action', position: [680, -140], parameters: { mode: 'manual', includeOtherFields: true, assignments: { assignments: [{ id: 'support-route-category', name: 'route_category', value: 'support', type: 'string' }] }, options: { dotNotation: true, ignoreConversionErrors: false } } }, output: [{ route_category: 'support', category: 'support' }] });
const operations = node({ type: 'n8n-nodes-base.set', version: 3.5, config: { name: 'Prepare Operations Task Action', position: [680, 20], parameters: { mode: 'manual', includeOtherFields: true, assignments: { assignments: [{ id: 'operations-route-category', name: 'route_category', value: 'operations', type: 'string' }] }, options: { dotNotation: true, ignoreConversionErrors: false } } }, output: [{ route_category: 'operations', category: 'operations' }] });
const spam = node({ type: 'n8n-nodes-base.set', version: 3.5, config: { name: 'Prepare Reversible Spam Quarantine', position: [680, 180], parameters: { mode: 'manual', includeOtherFields: true, assignments: { assignments: [{ id: 'spam-route-category', name: 'route_category', value: 'spam', type: 'string' }] }, options: { dotNotation: true, ignoreConversionErrors: false } } }, output: [{ route_category: 'spam', category: 'spam' }] });
const other = node({ type: 'n8n-nodes-base.set', version: 3.5, config: { name: 'Prepare Other Human Review', position: [680, 340], parameters: { mode: 'manual', includeOtherFields: true, assignments: { assignments: [{ id: 'other-route-category', name: 'route_category', value: 'other', type: 'string' }] }, options: { dotNotation: true, ignoreConversionErrors: false } } }, output: [{ route_category: 'other', category: 'other' }] });
const fallback = node({ type: 'n8n-nodes-base.set', version: 3.5, config: { name: 'Prepare Unmatched Human Review', position: [680, 500], parameters: { mode: 'manual', includeOtherFields: true, assignments: { assignments: [{ id: 'fallback-route-category', name: 'route_category', value: 'other', type: 'string' }] }, options: { dotNotation: true, ignoreConversionErrors: false } } }, output: [{ route_category: 'other', category: 'other' }] });

const format = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Format Business Routing Outcome', position: [1260, -120],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const policy = $('Evaluate Conservative Routing Policy').item.json || {};
const claim = $('Claim Business Routing Attempt').item.json || {};
const persistence = $('Persist Internal Business Action').item.json || {};
const result = { ...persistence, ...($json || {}) };
if (result.error || !result.action_status && !['duplicate', 'review'].includes(claim.claim_status)) return { json: { schema_version: '2.4', status: 'database_failure', result: 'database_failure', route: 'business', error_code: 'BUSINESS_ROUTING_DATABASE_FAILURE', error_description: 'Business action persistence failed; no successful business action is reported.', incoming_email_id: policy.incoming_email_id, classification_result_id: policy.classification_result_id } };
if (claim.claim_status === 'duplicate' || result.action_status === 'duplicate') return { json: { schema_version: '2.4', status: 'duplicate', result: 'duplicate', route: 'business', incoming_email_id: policy.incoming_email_id, classification_result_id: policy.classification_result_id, business_action: result } };
const review = policy.force_review || result.action_type === 'human_review' || result.action_status === 'review';
return { json: { schema_version: '2.4', status: review ? 'review' : 'accepted', result: review ? 'review' : 'accepted', route: 'business', incoming_email_id: policy.incoming_email_id, classification_result_id: policy.classification_result_id, category: policy.category, priority: policy.priority, business_action: result, business_integration: { approval_id: result.approval_id || null, approval_required: result.approval_required === true, notification_id: result.notification_id || null, notification_status: result.notification_status || null, notification_type: result.notification_type || null }, review_reasons: policy.review_reasons || [] } };` },
    output: [{ schema_version: '2.4', status: 'accepted', result: 'accepted', route: 'business', business_action: { action_type: 'sales_lead' } }],
  },
});

const formatClaimResult = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Format Existing or Pending Routing', position: [260, 100], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const policy = $('Evaluate Conservative Routing Policy').item.json || {};
const claim = $json || {};
const status = claim.error ? 'database_failure' : (claim.claim_status === 'duplicate' ? 'duplicate' : (claim.claim_status === 'in_progress' ? 'routing_pending' : 'review'));
return { json: { schema_version: '2.4', status, result: status, route: 'business', incoming_email_id: policy.incoming_email_id, classification_result_id: policy.classification_result_id, claim } };` }, output: [{ schema_version: '2.4', status: 'duplicate', result: 'duplicate', route: 'business' }] },
});

const formatInvalid = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Format Invalid Classification Review', position: [-360, 240], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const policy = $('Evaluate Conservative Routing Policy').item.json || {};
return { json: { schema_version: '2.4', status: 'review', result: 'review', route: 'business', error_code: policy.review_reason_code || 'INVALID_CLASSIFICATION_INPUT', error_description: policy.review_reason_description || 'The classification cannot be routed as a successful business action.', incoming_email_id: policy.incoming_email_id || null, classification_result_id: policy.classification_result_id || null, review_reasons: policy.review_reasons || [] } };` }, output: [{ schema_version: '2.4', status: 'review', result: 'review', route: 'business' }] },
});

const note = node({ type: 'n8n-nodes-base.stickyNote', version: 1, config: { name: 'Phase 2.4 Routing Policy Notes', position: [-1180, -380], parameters: { content: '## Phase 2.4 — Intelligent Business Routing\n\nOnly succeeded classifications enter this workflow. Model-reported confidence is not calibrated probability. The `other` category always enters human review because held-out recall was 35%. Low confidence and high-risk terms also enter review.\n\nActions are internal PostgreSQL records only: sales leads, finance requests, support tickets, operations tasks, reversible spam quarantine, or human review. No email, payment, deletion, approval, or external action is performed.', width: 620, height: 300, color: 6 } } });

const categoryPath = routeCategory
  .onCase(0, sales.to(persist))
  .onCase(1, finance.to(persist))
  .onCase(2, support.to(persist))
  .onCase(3, operations.to(persist))
  .onCase(4, spam.to(persist))
  .onCase(5, other.to(persist))
  .onCase(6, fallback.to(persist));
const claimedPath = claimed
  .onTrue(reviewDecision.onTrue(persist.to(integration.to(format))).onFalse(categoryPath))
  .onFalse(formatClaimResult);

export default workflow('phase-2-4-business-router', 'NEXUS OPS | Business Router')
  .add(receive)
  .to(policy)
  .to(claimable.onTrue(claim).onFalse(formatInvalid))
  .add(claim)
  .to(claimedPath)
  .add(note);
