import { workflow, node, trigger, newCredential, expr } from '@n8n/workflow-sdk';

const manual = trigger({
  type: 'n8n-nodes-base.manualTrigger', version: 1,
  config: {
    name: 'Manual Phase 4E.2 Controlled Recovery', position: [-960, 0], parameters: {},
  },
  output: [{}],
});

const recoveryInput = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Build Scoped Recovery Request', position: [-740, 0],
    parameters: {
      mode: 'runOnceForEachItem', language: 'javaScript',
      jsCode: `return { json: {
  incoming_email_id: 76,
  gmail_message_id: '1a2285e33b50ce35',
  gmail_thread_id: '',
  label_name: 'NEXUS_OPS_TEST',
  label_id: 'Label_8285720738234938675',
  mock_mode: false,
  mock_message: '{}',
  pdf_base64: '',
  correlation_id: 'gmail:1a2285e33b50ce35:phase-4e-2-recovery',
  received_at: '2026-11-29T17:33:00.000Z',
  max_bytes: '10485760',
  max_attachments: '10',
  no_external_action: true,
} };`,
    },
    output: [{ incoming_email_id: 76, gmail_message_id: '1a2285e33b50ce35', gmail_thread_id: '', label_name: 'NEXUS_OPS_TEST', label_id: 'Label_8285720738234938675', mock_mode: false, mock_message: '{}', pdf_base64: '', correlation_id: 'gmail:1a2285e33b50ce35:phase-4e-2-recovery', received_at: '2026-11-29T17:33:00.000Z', max_bytes: '10485760', max_attachments: '10', no_external_action: true }],
  },
});

const verifyDurable = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Verify Durable Invoice Recovery Evidence', position: [40, 0],
    parameters: {
      mode: 'runOnceForAllItems', language: 'javaScript',
      jsCode: `const items = $input.all();
const original = $('Build Scoped Recovery Request').first().json || {};
if (items.length === 0) throw new Error('INVOICE_RECOVERY_EMPTY_RESULT');
const results = items.map((item, index) => {
  const value = item.json || {};
  const envelope = value.event_envelope || {};
  return {
    item_index: index,
    result: String(value.result || value.processing_outcome || ''),
    invoice_id: Number(value.invoice_id),
    gmail_message_id: String(value.gmail_message_id || envelope.gmail_message_id || original.gmail_message_id || ''),
    provider_attachment_id: String(value.provider_attachment_id || envelope.provider_attachment_id || ''),
    correlation_id: String(value.correlation_id || envelope.correlation_id || original.correlation_id || ''),
    durability_status: String(envelope.durability_status || value.durability_status || ''),
  };
});
const successful = results.filter((value) => ['created', 'duplicate'].includes(value.result) && Number.isSafeInteger(value.invoice_id) && value.invoice_id > 0 && value.durability_status === 'recorded');
const failed = results.filter((value) => ['failed', 'rejected', 'review'].includes(value.result) || value.durability_status === 'failed');
if (failed.length > 0) throw new Error('INVOICE_RECOVERY_UNSUCCESSFUL_RESULT');
if (successful.length !== 1) throw new Error('INVOICE_RECOVERY_EXPECTED_ONE_DURABLE_INVOICE');
const chosen = successful[0];
if (!chosen.gmail_message_id || !chosen.correlation_id) throw new Error('INVOICE_RECOVERY_MISSING_CORRELATION');
return [{ json: {
  recovery_verified: true,
  invoice_id: chosen.invoice_id,
  gmail_message_id: chosen.gmail_message_id,
  provider_attachment_id: chosen.provider_attachment_id,
  correlation_id: chosen.correlation_id,
  child_result_count: results.length,
  result_envelope: { processing_outcome: chosen.result, durability_status: chosen.durability_status, correlation_id: chosen.correlation_id },
  no_external_action: true,
}, pairedItem: items.map((_, index) => ({ item: index })) }];`,
    },
    output: [{ recovery_verified: true, invoice_id: 97, gmail_message_id: '1a2285e33b50ce35', correlation_id: 'gmail:1a2285e33b50ce35:phase-4e-2-recovery:part:0.1', child_result_count: 3, result_envelope: { processing_outcome: 'created', durability_status: 'recorded' }, no_external_action: true }],
  },
});

const correction = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Record Auditable Operations Routing Correction', position: [-500, 0],
    parameters: {
      resource: 'database', operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.record_gmail_attachment_routing_correction($1::bigint, $2::text, $3::text, $4::text);',
      options: {
        queryBatching: 'single',
        queryReplacement: expr('{{ [ $("Build Scoped Recovery Request").first().json.incoming_email_id, $("Verify Durable Invoice Recovery Evidence").first().json.gmail_message_id, "Invoice attachment supersedes the earlier generic operations route after durable invoice recovery", $("Verify Durable Invoice Recovery Evidence").first().json.correlation_id ] }}'),
        treatQueryParametersInSingleQuotesAsText: false,
        replaceEmptyStrings: false,
      },
    },
    onError: 'stopWorkflow',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ correction_status: 'recorded', incoming_email_id: 76, operations_task_id: 5, notification_id: 67, no_external_action: true }],
  },
});

const retrieve = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Retrieve and Process Existing Gmail Message 76', position: [-180, 0],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: 'BAo8zWQICmtRR0P3' }, mode: 'once',
      workflowInputs: {
        mappingMode: 'defineBelow',
        value: {
          gmail_message_id: expr('{{ $("Build Scoped Recovery Request").item.json.gmail_message_id }}'),
          gmail_thread_id: expr('{{ $("Build Scoped Recovery Request").item.json.gmail_thread_id }}'),
          label_name: expr('{{ $("Build Scoped Recovery Request").item.json.label_name }}'),
          label_id: expr('{{ $("Build Scoped Recovery Request").item.json.label_id }}'),
          mock_mode: expr('{{ $("Build Scoped Recovery Request").item.json.mock_mode }}'),
          mock_message: expr('{{ $("Build Scoped Recovery Request").item.json.mock_message }}'),
          correlation_id: expr('{{ $("Build Scoped Recovery Request").item.json.correlation_id }}'),
          received_at: expr('{{ $("Build Scoped Recovery Request").item.json.received_at }}'),
          max_bytes: expr('{{ $("Build Scoped Recovery Request").item.json.max_bytes }}'),
          max_attachments: expr('{{ $("Build Scoped Recovery Request").item.json.max_attachments }}'),
          pdf_base64: expr('{{ $("Build Scoped Recovery Request").item.json.pdf_base64 }}'),
        },
        schema: [
          { id: 'gmail_message_id', displayName: 'gmail_message_id', required: true, type: 'string' },
          { id: 'gmail_thread_id', displayName: 'gmail_thread_id', required: true, type: 'string' },
          { id: 'label_name', displayName: 'label_name', required: true, type: 'string' },
          { id: 'label_id', displayName: 'label_id', required: true, type: 'string' },
          { id: 'mock_mode', displayName: 'mock_mode', required: true, type: 'boolean' },
          { id: 'mock_message', displayName: 'mock_message', required: true, type: 'string' },
          { id: 'correlation_id', displayName: 'correlation_id', required: true, type: 'string' },
          { id: 'received_at', displayName: 'received_at', required: true, type: 'string' },
          { id: 'max_bytes', displayName: 'max_bytes', required: true, type: 'string' },
          { id: 'max_attachments', displayName: 'max_attachments', required: true, type: 'string' },
          { id: 'pdf_base64', displayName: 'pdf_base64', required: true, type: 'string' },
        ],
      },
      options: { waitForSubWorkflow: true },
    },
    onError: 'stopWorkflow',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ retrieval_status: 'retrieved', gmail_message_id: '1a2285e33b50ce35', no_external_action: true }],
  },
});

const result = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Summarize Controlled Recovery Envelope', position: [100, 0],
    parameters: {
      mode: 'runOnceForAllItems', language: 'javaScript',
      jsCode: `const items = $input.all();
const row = items[0]?.json || {};
const verified = $('Verify Durable Invoice Recovery Evidence').first().json || {};
return [{ json: {
  recovery: 'phase-4e-4',
  gmail_message_id: verified.gmail_message_id,
  invoice_id: verified.invoice_id,
  correction: row,
  result_envelope: verified.result_envelope,
  no_external_action: true,
}, pairedItem: items.map((_, index) => ({ item: index })) }];`,
    },
    output: [{ recovery: 'phase-4e-4', gmail_message_id: '1a2285e33b50ce35', invoice_id: 97, correction: { correction_status: 'recorded' }, result_envelope: { processing_outcome: 'created', durability_status: 'recorded' }, no_external_action: true }],
  },
});

export default workflow('phase-4e-2-controlled-live-invoice-recovery', 'NEXUS OPS | Phase 4E.2 Controlled Live Invoice Recovery')
  .add(manual)
  .to(recoveryInput)
  .to(retrieve)
  .to(verifyDurable)
  .to(correction)
  .to(result)
  .group('Scoped Live Recovery', [recoveryInput, retrieve, verifyDurable, correction, result], { description: 'Manual-only recovery for Gmail message 76. Retrieves and durably verifies the invoice before applying the auditable historical routing supersession. No trigger, payment, email send, offset reset, or automatic approval.' });
