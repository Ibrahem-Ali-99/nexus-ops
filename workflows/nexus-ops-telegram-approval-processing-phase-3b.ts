import { workflow, node, trigger, ifElse, newCredential, expr } from '@n8n/workflow-sdk';

const receiveUpdate = trigger({
  type: 'n8n-nodes-base.executeWorkflowTrigger',
  version: 1.3,
  config: {
    name: 'Receive Telegram Update',
    position: [-1080, 0],
    parameters: { inputSource: 'passthrough' },
    output: [{ update_id: 1001, callback_query: { id: 'mock-callback', data: 'n:1:opaque-token:approve:evt-1' } }],
  },
});

const parseUpdate = node({
  type: 'n8n-nodes-base.code',
  version: 2,
  config: {
    name: 'Parse Telegram Approval Update',
    position: [-820, 0],
    parameters: {
      mode: 'runOnceForEachItem',
      language: 'javaScript',
      jsCode: `const input = $json || {};
const update = input.result && typeof input.result === 'object' ? input.result : input;
const callback = update.callback_query && typeof update.callback_query === 'object' ? update.callback_query : {};
const message = callback.message && typeof callback.message === 'object' ? callback.message : {};
const chat = message.chat && typeof message.chat === 'object' ? message.chat : {};
const actor = callback.from && typeof callback.from === 'object' ? callback.from : {};
const data = typeof callback.data === 'string' ? callback.data : '';
const parts = data.split(':');
const decision = parts[3] || '';
const validDecision = ['approve', 'reject', 'review'].includes(decision);
const approvalId = Number(parts[1]);
const actorUserId = Number(actor.id);
const chatId = Number(chat.id);
const rawUpdateId = update.update_id;
const parsedUpdateId = typeof rawUpdateId === 'number' ? rawUpdateId : (typeof rawUpdateId === 'string' && /^\\d+$/.test(rawUpdateId) ? Number(rawUpdateId) : Number.NaN);
const validUpdateId = Number.isSafeInteger(parsedUpdateId) && parsedUpdateId >= 0 && parsedUpdateId < Number.MAX_SAFE_INTEGER;
const valid = Boolean(callback.id) && (parts.length === 4 || parts.length === 5) && parts[0] === 'n' && Number.isInteger(approvalId) && approvalId > 0 && typeof parts[2] === 'string' && parts[2].length >= 16 && parts[2].length <= 128 && validDecision && Number.isInteger(actorUserId) && Number.isInteger(chatId);
return { json: {
  update_id: validUpdateId ? parsedUpdateId : null,
  is_callback: valid,
  approval_id: valid ? approvalId : null,
  token_hash: valid ? parts[2] : null,
  decision: valid ? decision : null,
  actor_user_id: Number.isInteger(actorUserId) ? actorUserId : null,
  chat_id: Number.isInteger(chatId) ? chatId : null,
  query_id: String(callback.id || ''),
  replay_key: callback.id ? 'telegram:' + String(callback.id) : (validUpdateId ? 'telegram:update:' + String(parsedUpdateId) : ''),
  decision_reason: null,
  source_mutation: 'none',
} };`,
    },
  output: [{ update_id: 1001, is_callback: true, approval_id: 1, token_hash: 'opaque-token-123456', decision: 'approve', actor_user_id: 1001, chat_id: 1001, query_id: 'mock-callback', replay_key: 'telegram:mock-callback' }],
  },
});

const callbackOnly = ifElse({
  version: 2.4,
  config: {
    name: 'Accept Callback Queries Only',
    position: [-560, 0],
    parameters: {
      conditions: {
        options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 },
        conditions: [{ leftValue: expr('{{ $json.is_callback }}'), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }],
        combinator: 'and',
      },
      options: { ignoreCase: false },
    },
    output: [{ is_callback: true }, { is_callback: false }],
  },
});

const resolveApproval = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Resolve Approval Atomically',
    position: [-260, 0],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.resolve_approval_for_telegram($1::bigint, $2::text, $3::text, $4::bigint, $5::bigint, $6::text, $7::text);',
      options: {
        queryBatching: 'single',
        queryReplacement: expr('{{ [ $("Parse Telegram Approval Update").item.json.approval_id, $("Parse Telegram Approval Update").item.json.token_hash, $("Parse Telegram Approval Update").item.json.decision, $("Parse Telegram Approval Update").item.json.actor_user_id, $("Parse Telegram Approval Update").item.json.chat_id, $("Parse Telegram Approval Update").item.json.replay_key, $("Parse Telegram Approval Update").item.json.decision_reason ] }}'),
        treatQueryParametersInSingleQuotesAsText: false,
        replaceEmptyStrings: false,
      },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ resolution: 'accepted', resulting_state: 'approved', approval_event_id: 1 }],
  },
});

const answerCallback = node({
  type: 'n8n-nodes-base.telegram',
  version: 1.2,
  config: {
    name: 'Acknowledge Telegram Callback',
    position: [40, 0],
    parameters: {
      resource: 'callback',
      operation: 'answerQuery',
      queryId: expr('{{ $("Parse Telegram Approval Update").item.json.query_id }}'),
      additionalFields: {
        show_alert: false,
        text: 'Processing request',
      },
    },
    onError: 'continueErrorOutput',
    retryOnFail: false,
    credentials: { telegramApi: newCredential('NEXUS OPS Telegram Bot') },
    output: [{ ok: true, result: true }],
  },
});

const recordAckSuccess = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Record Callback Acknowledgement Success',
    position: [300, -120],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.record_telegram_operational_event($1::text, $2::bigint, $3::text, $4::bigint, $5::text, $6::text, $7::jsonb);',
      options: {
        queryBatching: 'single',
        queryReplacement: expr('{{ [ "callback_acknowledged", $("Parse Telegram Approval Update").item.json.update_id, $("Parse Telegram Approval Update").item.json.query_id, $("Parse Telegram Approval Update").item.json.approval_id, null, null, JSON.stringify({non_blocking: true}) ] }}'),
        treatQueryParametersInSingleQuotesAsText: false,
        replaceEmptyStrings: false,
      },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
  },
});

const recordAckFailure = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Record Callback Acknowledgement Failure',
    position: [300, 120],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.record_telegram_operational_event($1::text, $2::bigint, $3::text, $4::bigint, $5::text, $6::text, $7::jsonb);',
      options: {
        queryBatching: 'single',
        queryReplacement: expr('{{ [ "callback_acknowledgement_failed", $("Parse Telegram Approval Update").item.json.update_id, $("Parse Telegram Approval Update").item.json.query_id, $("Parse Telegram Approval Update").item.json.approval_id, "TELEGRAM_CALLBACK_QUERY_EXPIRED_OR_INVALID", "Telegram rejected callback acknowledgement; decision handling continued.", JSON.stringify({non_blocking: true}) ] }}'),
        treatQueryParametersInSingleQuotesAsText: false,
        replaceEmptyStrings: false,
      },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
  },
});

const buildEventEnvelope = node({
  type: 'n8n-nodes-base.code',
  version: 2,
  config: {
    name: 'Build Telegram Event Envelope',
    position: [40, 260],
    parameters: {
      mode: 'runOnceForEachItem',
      language: 'javaScript',
      jsCode: `const parsed = $("Parse Telegram Approval Update").item.json || {};
const resolved = $("Resolve Approval Atomically").item.json || {};
const acknowledgementFailed = $("Record Callback Acknowledgement Failure").isExecuted === true;
const updateId = Number(parsed.update_id);
const correlationId = String(parsed.replay_key || '');
const outcome = String(resolved.resolution || 'unresolved');
const durableOutcomes = new Set(['accepted', 'terminal', 'replayed', 'unauthorized', 'invalid_token', 'expired']);
if (!Number.isSafeInteger(updateId) || updateId < 0) throw new Error('INVALID_EVENT_ENVELOPE_UPDATE_ID');
if (!correlationId) throw new Error('MISSING_EVENT_ENVELOPE_CORRELATION_ID');
return { json: {
  update_id: updateId,
  approval_id: parsed.approval_id,
  query_id: parsed.query_id,
  correlation_id: correlationId,
  processing_outcome: outcome,
  durability_status: durableOutcomes.has(outcome) ? 'durable' : 'unresolved',
  acknowledgement_status: acknowledgementFailed ? 'failed' : 'acknowledged',
  event_envelope: {
    schema_version: 'nexus.ops.telegram.event.v1',
    event_type: 'telegram_callback_processed',
    update_id: updateId,
    processing_outcome: outcome,
    durability_status: durableOutcomes.has(outcome) ? 'durable' : 'unresolved',
    acknowledgement_status: acknowledgementFailed ? 'failed' : 'acknowledged',
    correlation: {
      correlation_id: correlationId,
      callback_query_id: String(parsed.query_id || ''),
      approval_id: parsed.approval_id,
    },
  },
  resolution: resolved.resolution || null,
  resulting_state: resolved.resulting_state || null,
  approval_event_id: resolved.approval_event_id || null,
} };`,
    },
  },
});

export default workflow('phase-3b-telegram-approval-processing', 'NEXUS OPS | Telegram Approval Processing')
  .add(receiveUpdate)
  .to(parseUpdate)
  .to(callbackOnly.onTrue(answerCallback.onError(recordAckFailure).to(recordAckSuccess.to(resolveApproval.to(buildEventEnvelope)))))
  .group('Approval Decision', [parseUpdate, callbackOnly, answerCallback, recordAckSuccess, recordAckFailure, resolveApproval, buildEventEnvelope], { description: 'Preserves callback identity, emits redacted acknowledgement telemetry, resolves the decision, and returns an explicit event envelope.' });
