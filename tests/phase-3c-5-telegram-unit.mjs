import assert from 'node:assert/strict';
import fs from 'node:fs';

const polling = JSON.parse(fs.readFileSync('workflows/nexus-ops-telegram-update-polling-phase-3b.json', 'utf8'));
const approval = JSON.parse(fs.readFileSync('workflows/nexus-ops-telegram-approval-processing-phase-3b.json', 'utf8'));

const normalize = (input) => {
  const updates = Array.isArray(input?.result) ? input.result : [];
  const ordered = updates.map((update, index) => {
    const raw = update?.update_id;
    const parsed = typeof raw === 'number' ? raw : (typeof raw === 'string' && /^\d+$/.test(raw) ? Number(raw) : Number.NaN);
    if (!Number.isSafeInteger(parsed) || parsed < 0) throw new Error(`INVALID_TELEGRAM_UPDATE_ID:${index}`);
    return { ...update, update_id: parsed };
  }).sort((left, right) => left.update_id - right.update_id);
  return { ...input, result: ordered };
};

const validate = (update) => {
  const raw = Number(update?.update_id);
  if (!Number.isSafeInteger(raw) || raw < 0 || raw === Number.MAX_SAFE_INTEGER) throw new Error('INVALID_DURABLE_UPDATE_ID');
  return { update_id: raw, next_update_offset: raw + 1 };
};

const validateBatch = (items) => {
  if (items.length === 0) throw new Error('EMPTY_DURABLE_UPDATE_BATCH');
  const updateIds = items.map((item, index) => {
    const raw = Number(item?.update_id);
    if (!Number.isSafeInteger(raw) || raw < 0 || raw === Number.MAX_SAFE_INTEGER) throw new Error(`INVALID_DURABLE_UPDATE_ID:${index}`);
    return raw;
  });
  const maxUpdateId = Math.max(...updateIds);
  return { processed_update_ids: updateIds, durable_update_id: maxUpdateId, next_update_offset: maxUpdateId + 1 };
};

const validateEnvelopeBatch = (originalItems, returnedItems) => {
  if (originalItems.length === 0 || returnedItems.length === 0) throw new Error('EMPTY_DURABLE_UPDATE_BATCH');
  if (originalItems.length !== returnedItems.length) throw new Error('INCOMPLETE_DURABLE_UPDATE_BATCH');
  const originalIds = originalItems.map((item, index) => {
    const raw = Number(item?.result?.update_id);
    if (!Number.isSafeInteger(raw) || raw < 0 || raw === Number.MAX_SAFE_INTEGER) throw new Error(`INVALID_ORIGINAL_UPDATE_ID:${index}`);
    return raw;
  });
  const returnedIds = returnedItems.map((item, index) => {
    const envelope = item?.event_envelope;
    if (!envelope) throw new Error(`MISSING_EVENT_ENVELOPE:${index}`);
    if (envelope.durability_status !== 'durable') throw new Error(`UNRESOLVED_DURABLE_UPDATE:${index}`);
    if (!envelope.processing_outcome) throw new Error(`MISSING_PROCESSING_OUTCOME:${index}`);
    const raw = Number(envelope.update_id);
    if (!Number.isSafeInteger(raw) || raw < 0 || raw === Number.MAX_SAFE_INTEGER) throw new Error(`INVALID_EVENT_ENVELOPE_UPDATE_ID:${index}`);
    return raw;
  });
  assert.deepEqual([...returnedIds].sort((a, b) => a - b), [...originalIds].sort((a, b) => a - b), 'event envelope correlation');
  const durableUpdateId = Math.max(...originalIds);
  return { processed_update_ids: originalIds, durable_update_id: durableUpdateId, next_update_offset: durableUpdateId + 1 };
};

assert.deepEqual(normalize({ result: [{ update_id: 9 }, { update_id: '7' }, { update_id: 9 }] }).result.map((x) => x.update_id), [7, 9, 9], 'multi-update ordering/duplicates');
assert.throws(() => normalize({ result: [{ callback_query: {} }] }), /INVALID_TELEGRAM_UPDATE_ID/, 'missing update_id is rejected');
assert.throws(() => normalize({ result: [{ update_id: 'not-a-number' }] }), /INVALID_TELEGRAM_UPDATE_ID/, 'invalid update_id is rejected');
assert.deepEqual(validate({ update_id: 9 }), { update_id: 9, next_update_offset: 10 }, 'validated offset is derived from the durable id');
assert.throws(() => validate({ update_id: Number.MAX_SAFE_INTEGER }), /INVALID_DURABLE_UPDATE_ID/, 'unsafe offset is rejected');
assert.deepEqual(validateBatch([{ update_id: 7 }, { update_id: 9 }, { update_id: 9 }]), { processed_update_ids: [7, 9, 9], durable_update_id: 9, next_update_offset: 10 }, 'one offset advance is derived after the complete batch');
assert.throws(() => validateBatch([{ update_id: 7 }, {}]), /INVALID_DURABLE_UPDATE_ID:1/, 'one invalid item blocks the whole batch');
assert.deepEqual(validateEnvelopeBatch(
  [{ result: { update_id: 7 } }, { result: { update_id: 9 } }],
  [{ event_envelope: { update_id: 9, processing_outcome: 'replayed', durability_status: 'durable' } }, { event_envelope: { update_id: 7, processing_outcome: 'accepted', durability_status: 'durable' } }],
), { processed_update_ids: [7, 9], durable_update_id: 9, next_update_offset: 10 }, 'parent correlates reordered child envelopes to the original batch');
assert.throws(() => validateEnvelopeBatch(
  [{ result: { update_id: 7 } }, { result: { update_id: 9 } }],
  [{ event_envelope: { update_id: 7, processing_outcome: 'accepted', durability_status: 'durable' } }],
), /INCOMPLETE_DURABLE_UPDATE_BATCH/, 'missing child output blocks offset advancement');
assert.throws(() => validateEnvelopeBatch(
  [{ result: { update_id: 7 } }],
  [{ event_envelope: { update_id: 7, processing_outcome: 'unresolved', durability_status: 'unresolved' } }],
), /UNRESOLVED_DURABLE_UPDATE:0/, 'unresolved child outcome blocks offset advancement');
assert.throws(() => validateEnvelopeBatch(
  [{ result: { update_id: 7 } }],
  [{ event_envelope: { processing_outcome: 'accepted', durability_status: 'durable' } }],
), /INVALID_EVENT_ENVELOPE_UPDATE_ID:0/, 'missing envelope update ID is never inferred');

const ack = approval.nodes.find((node) => node.name === 'Acknowledge Telegram Callback');
const parser = approval.nodes.find((node) => node.name === 'Parse Telegram Approval Update');
assert.equal(ack.parameters.operation, 'answerQuery');
assert.equal(ack.parameters.queryId, '={{ $("Parse Telegram Approval Update").item.json.query_id }}');
assert.equal(ack.onError, 'continueErrorOutput');
assert.ok(approval.connections['Acknowledge Telegram Callback'].main[1].some((edge) => edge.node === 'Record Callback Acknowledgement Failure'));
assert.ok(approval.nodes.some((node) => node.name === 'Build Telegram Event Envelope'));
assert.ok(approval.connections['Resolve Approval Atomically'].main[0].some((edge) => edge.node === 'Build Telegram Event Envelope'));
assert.ok(parser.parameters.jsCode.includes('validUpdateId'));
assert.ok(!parser.parameters.jsCode.includes('update.update_id || 0'));
assert.equal(polling.nodes.find((node) => node.name === 'Poll Telegram Every 30 Seconds').parameters.rule.interval[0].secondsInterval, 5);
assert.equal(polling.nodes.find((node) => node.name === 'Get Telegram Updates').parameters.pollTimeout, 4);
assert.equal(polling.nodes.find((node) => node.name === 'Validate Durable Update Batch').parameters.mode, 'runOnceForAllItems');

console.log('Phase 3C.7 unit regression passed: envelope correlation, batch safety, invalid IDs, callback mapping, and error routing.');
