import { workflow, node, trigger, ifElse, newCredential, expr } from '@n8n/workflow-sdk';

const schedule = trigger({
  type: 'n8n-nodes-base.scheduleTrigger',
  version: 1.4,
  config: {
    name: 'Poll Telegram Every 30 Seconds',
    position: [-1280, 0],
    parameters: { rule: { interval: [{ field: 'seconds', secondsInterval: 5 }] }, misfirePolicy: 'skip' },
  },
});

const claim = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Claim Telegram Polling Consumer',
    position: [-1020, 0],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.claim_telegram_polling_consumer($1::text, 15);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ "telegram-approval-poller" ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ claim_status: 'claimed', consumer_name: 'telegram-approval-poller', lease_token: 'mock-lease', next_update_offset: 0 }],
  },
});

const claimed = ifElse({
  version: 2.4,
  config: {
    name: 'Only One Poller May Continue',
    position: [-780, 0],
    parameters: {
      conditions: {
        options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 },
        conditions: [{ leftValue: expr('{{ $json.claim_status }}'), rightValue: 'claimed', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }],
        combinator: 'and',
      },
      options: { ignoreCase: false },
    },
    output: [{ claim_status: 'claimed' }, { claim_status: 'busy' }],
  },
});

const getUpdates = node({
  type: 'nexusOpsTelegramPolling',
  version: 1,
  config: {
    name: 'Get Telegram Updates',
    position: [-520, -120],
    parameters: {
      operation: 'getUpdates',
      offset: expr('{{ Number($("Claim Telegram Polling Consumer").item.json.next_update_offset || 0) }}'),
      limit: 100,
      pollTimeout: 4,
      allowedUpdates: '["callback_query"]',
    },
    credentials: { telegramApi: newCredential('NEXUS OPS Telegram Bot') },
    retryOnFail: true,
    maxTries: 3,
    waitBetweenTries: 5000,
    onError: 'continueRegularOutput',
    output: [{ ok: true, result: [{ update_id: 1001, callback_query: { id: 'mock-callback' } }] }],
  },
});

const normalizeUpdates = node({
  type: 'n8n-nodes-base.code',
  version: 2,
  config: {
    name: 'Normalize and Order Telegram Updates',
    position: [180, -300],
    parameters: {
      mode: 'runOnceForAllItems',
      language: 'javaScript',
      jsCode: `const input = $json || {};
const updates = Array.isArray(input.result) ? input.result : [];
const ordered = updates.map((update, index) => {
  const raw = update && update.update_id;
  const parsed = typeof raw === 'number' ? raw : (typeof raw === 'string' && /^\\d+$/.test(raw) ? Number(raw) : NaN);
  if (!Number.isSafeInteger(parsed) || parsed < 0) throw new Error('INVALID_TELEGRAM_UPDATE_ID:' + String(index));
  return { ...(update || {}), update_id: parsed };
}).sort((left, right) => left.update_id - right.update_id);
return { json: { ...input, result: ordered } };`,
    },
    onError: 'continueErrorOutput',
    retryOnFail: false,
  },
});

const apiSucceeded = ifElse({
  version: 2.4,
  config: {
    name: 'Telegram API Succeeded',
    position: [-260, -120],
    parameters: {
      conditions: {
        options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 },
        conditions: [{ leftValue: expr('{{ $json.ok }}'), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }],
        combinator: 'and',
      },
      options: { ignoreCase: false },
    },
    output: [{ ok: true, result: [{ update_id: 1001 }] }, { ok: false, error: 'mock poll failure' }],
  },
});

const hasUpdates = ifElse({
  version: 2.4,
  config: {
    name: 'Updates Available',
    position: [0, -220],
    parameters: {
      conditions: {
        options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 },
        conditions: [{ leftValue: expr('{{ $json.result }}'), operator: { type: 'array', operation: 'notEmpty', name: 'filter.operator.notEmpty' } }],
        combinator: 'and',
      },
      options: { ignoreCase: false },
    },
    output: [{ result: [{ update_id: 1001 }] }, { result: [] }],
  },
});

const splitUpdates = node({
  type: 'n8n-nodes-base.splitOut',
  version: 1.1,
  config: {
    name: 'Split Telegram Updates',
    position: [260, -300],
    parameters: { fieldToSplitOut: 'result', include: 'allOtherFields' },
    output: [{ update_id: 1001, callback_query: { id: 'mock-callback' }, lease_token: 'mock-lease' }],
  },
});

const processUpdate = node({
  type: 'n8n-nodes-base.executeWorkflow',
  version: 1.4,
  config: {
    name: 'Process Telegram Approval Update',
    position: [520, -300],
    parameters: {
      source: 'database',
      workflowId: { __rl: true, mode: 'id', value: 'YXWPCtTCxg4HuJe1' },
      mode: 'each',
      options: { waitForSubWorkflow: true },
    },
    output: [{ processed: true }],
  },
});

const advance = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Advance Offset After Durable Handling',
    position: [800, -300],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.advance_telegram_polling_offset($1::text, $2::text, $3::bigint);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ "telegram-approval-poller", $("Claim Telegram Polling Consumer").item.json.lease_token, $("Validate Durable Update Batch").item.json.next_update_offset ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ advance_telegram_polling_offset: true }],
  },
});

const validateDurableUpdateBatch = node({
  type: 'n8n-nodes-base.code',
  version: 2,
  config: {
    name: 'Validate Durable Update Batch',
    position: [780, -300],
    parameters: {
      mode: 'runOnceForAllItems',
      language: 'javaScript',
      jsCode: `const items = $input.all();
const originalItems = $("Split Telegram Updates").all();
if (items.length === 0 || originalItems.length === 0) throw new Error('EMPTY_DURABLE_UPDATE_BATCH');
if (items.length !== originalItems.length) throw new Error('INCOMPLETE_DURABLE_UPDATE_BATCH');
const readUpdateId = (value, code, index) => {
  const raw = Number(value);
  if (!Number.isSafeInteger(raw) || raw < 0 || raw === Number.MAX_SAFE_INTEGER) throw new Error(code + ':' + String(index));
  return raw;
};
const originalIds = originalItems.map((item, index) => readUpdateId(item.json && item.json.result && item.json.result.update_id, 'INVALID_ORIGINAL_UPDATE_ID', index));
const returnedIds = items.map((item, index) => {
  const envelope = item.json && item.json.event_envelope;
  if (!envelope) throw new Error('MISSING_EVENT_ENVELOPE:' + String(index));
  if (envelope.durability_status !== 'durable') throw new Error('UNRESOLVED_DURABLE_UPDATE:' + String(index));
  if (typeof envelope.processing_outcome !== 'string' || envelope.processing_outcome.length === 0) throw new Error('MISSING_PROCESSING_OUTCOME:' + String(index));
  return readUpdateId(envelope.update_id, 'INVALID_EVENT_ENVELOPE_UPDATE_ID', index);
});
const sortIds = (ids) => ids.slice().sort((left, right) => left - right);
if (JSON.stringify(sortIds(originalIds)) !== JSON.stringify(sortIds(returnedIds))) throw new Error('EVENT_ENVELOPE_CORRELATION_MISMATCH');
const maxUpdateId = Math.max(...originalIds);
return [{ json: {
  ...items[items.length - 1].json,
  batch_envelope: {
    schema_version: 'nexus.ops.telegram.event.v1',
    event_type: 'telegram_callback_batch_processed',
    update_ids: originalIds,
    durable_update_id: maxUpdateId,
    durability_status: 'durable',
    event_count: items.length,
  },
  processed_update_ids: originalIds,
  durable_update_id: maxUpdateId,
  next_update_offset: maxUpdateId + 1,
} }];`,
    },
    onError: 'continueErrorOutput',
    retryOnFail: false,
  },
});

const recordInvalidUpdate = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Record Invalid Telegram Update',
    position: [520, -40],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.record_telegram_operational_event($1::text, $2::bigint, $3::text, $4::bigint, $5::text, $6::text, $7::jsonb);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ "invalid_update", null, null, null, "INVALID_TELEGRAM_UPDATE_ID", "Telegram update rejected before processing.", JSON.stringify({source: "telegram_polling", non_blocking: true}) ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
  },
});

const releaseEmpty = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Release Polling Lease Without Advancing',
    position: [260, -40],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.release_telegram_polling_consumer($1::text, $2::text);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ "telegram-approval-poller", $("Claim Telegram Polling Consumer").item.json.lease_token ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ release_telegram_polling_consumer: true }],
  },
});

export default workflow('phase-3b-telegram-update-polling', 'NEXUS OPS | Telegram Update Polling')
  .add(schedule)
  .to(claim)
  .to(claimed.onTrue(getUpdates.to(apiSucceeded.onTrue(hasUpdates.onTrue(normalizeUpdates.to(splitUpdates.to(processUpdate.to(validateDurableUpdateBatch.to(advance))))).onFalse(releaseEmpty)).onFalse(releaseEmpty))).onFalse(releaseEmpty))
  .group('Persistent Telegram Polling', [claim, claimed, getUpdates, apiSucceeded, hasUpdates, normalizeUpdates, splitUpdates, processUpdate, validateDurableUpdateBatch, advance, recordInvalidUpdate, releaseEmpty], { description: 'Uses a single database lease, validates and orders every update batch, delegates durable handling, and advances once after the complete batch.' });
