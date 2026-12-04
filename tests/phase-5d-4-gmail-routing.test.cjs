const assert = require('node:assert/strict');
const test = require('node:test');
const vm = require('node:vm');
const workflow = require('../workflows/nexus-ops-gmail-ingestion-phase-5d-1.export.json');

const adapterName = 'Normalize Gmail Message Adapter';
const decision = workflow.nodes.find(({ name }) => name === 'Decide Gmail Attachment-First Routing');

function part(message, suffix, outcome, fields = {}) {
  const correlation = 'gmail:' + message + ':part:' + suffix;
  return {
    json: {
      gmail_message_id: message,
      correlation_id: correlation,
      event_envelope: {
        gmail_message_id: message,
        correlation_id: correlation,
        processing_outcome: outcome,
        durability_status: 'recorded',
      },
      ...fields,
    },
  };
}

function decide(messages, parts) {
  const originals = messages.map((message_id) => ({ json: { message_id, label_allowed: true } }));
  const context = {
    $input: { all: () => parts },
    $: (nodeName) => {
      assert.equal(nodeName, adapterName);
      return { all: () => originals };
    },
  };
  const result = vm.runInNewContext('(function () {\n' + decision.parameters.jsCode + '\n})()', context);
  return JSON.parse(JSON.stringify(result)).map(({ json }) => json);
}

test('out-of-order MIME parts produce one ordered decision for each original message', () => {
  const decisions = decide(['multipart', 'invoice', 'unrelated', 'failure', 'missing'], [
    part('invoice', '0.2', 'skipped_unrelated', { attachment_present: true }),
    part('multipart', '0.1', 'skipped_unrelated'),
    part('unrelated', '0.1', 'skipped_unrelated', { attachment_present: true }),
    part('invoice', '0.1', 'created', { processing_status: 'completed', invoice_id: 9 }),
    part('failure', '0', 'retrieval_failed'),
    part('multipart', '0.0', 'skipped_unrelated'),
  ]);

  assert.deepEqual(decisions.map((value) => [
    value.message_id, value.route_email, value.has_attachments, value.attachment_processing_outcome,
  ]), [
    ['multipart', true, false, 'no_eligible_invoice_attachment'],
    ['invoice', false, true, 'invoice_attachment_path'],
    ['unrelated', true, true, 'unrelated_attachment'],
    ['failure', false, false, 'retryable_attachment_failure'],
    ['missing', false, false, 'retryable_attachment_failure'],
  ]);
  assert.deepEqual(decisions[0].attachment_rows.map((row) => row.correlation_id), [
    'gmail:multipart:part:0.0', 'gmail:multipart:part:0.1',
  ]);
});

test('a replayed invoice stays on the invoice path and a failed part blocks ordinary intake', () => {
  const [replay, mixed] = decide(['replay', 'mixed'], [
    part('replay', '0', 'replay_ignored', { processing_status: 'duplicate' }),
    part('mixed', '0', 'created', { processing_status: 'completed', invoice_id: 10 }),
    part('mixed', '1', 'retrieval_failed'),
  ]);
  assert.equal(replay.attachment_processing_outcome, 'invoice_attachment_path');
  assert.equal(mixed.attachment_processing_outcome, 'retryable_attachment_failure');
  assert.equal(mixed.invoice_attachment_processed, true);
  assert.equal(mixed.route_email, false);
});

test('a mismatched result cannot be attached to another message', () => {
  const mixed = part('first', '0', 'skipped_unrelated', { gmail_message_id: 'second' });
  assert.throws(() => decide(['first', 'second'], [mixed]), /GMAIL_ATTACHMENT_RESULT_CORRELATION_INVALID/);
});
