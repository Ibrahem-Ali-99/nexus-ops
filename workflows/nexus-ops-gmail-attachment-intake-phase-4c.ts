import { workflow, node, trigger, ifElse, sticky, newCredential, expr } from '@n8n/workflow-sdk';

const receive = trigger({
  type: 'n8n-nodes-base.executeWorkflowTrigger', version: 1.3,
  config: {
    name: 'Receive Gmail Invoice Attachment', position: [-1500, 0],
    parameters: {
      inputSource: 'workflowInputs',
      workflowInputs: { values: [
        { name: 'gmail_message_id', type: 'string' },
        { name: 'gmail_thread_id', type: 'string' },
        { name: 'label_name', type: 'string' },
        { name: 'provider_attachment_id', type: 'string' },
        { name: 'file_name', type: 'string' },
        { name: 'claimed_mime_type', type: 'string' },
        { name: 'correlation_id', type: 'string' },
        { name: 'received_at', type: 'string' },
        { name: 'max_bytes', type: 'string' },
        { name: 'max_pages', type: 'string' },
        { name: 'pdf_base64', type: 'string' },
      ], },
    },
    output: [{ gmail_message_id: 'synthetic-message-4c', gmail_thread_id: 'synthetic-thread-4c', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-0', file_name: 'invoice.pdf', claimed_mime_type: 'application/pdf', correlation_id: 'gmail:synthetic-message-4c:attachment-0', received_at: '2026-11-29T10:00:00.000Z', max_bytes: '10485760', max_pages: '20', pdf_base64: '' }],
  },
});

const materialize = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Materialize Gmail PDF Binary', position: [-1360, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const encoded = String($json.pdf_base64 || '').replace(/-/g, '+').replace(/_/g, '/');
if (!encoded) return { json: $json, binary: $binary };
const bytes = Buffer.from(encoded, 'base64');
return { json: { ...$json, decoded_size_bytes: bytes.length }, binary: { data: { data: bytes.toString('base64'), fileName: String($json.file_name || 'attachment.pdf'), mimeType: 'application/pdf' } } };` },
    output: [{ pdf_base64: 'JVBERi0xLjQ=', decoded_size_bytes: 1234, max_bytes: '10485760', max_pages: '20' }],
  },
});

const guard = node({
  type: 'CUSTOM.nexusOpsDocumentGuard', version: 1,
  config: {
    name: 'NEXUS OPS Attachment Guard', position: [-1240, 0],
    parameters: { binaryProperty: 'data', maxBytes: expr('{{ Number($json.max_bytes || 10485760) }}'), maxPages: expr('{{ Number($json.max_pages || 20) }}') },
    output: [{ document_guard: { integrity_status: 'valid', sha256: '0'.repeat(64), size_bytes: 1234, mime_type: 'application/pdf', page_count: 1, max_pages: 20 } }],
  },
});

const prepare = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Prepare Gmail Attachment Intake', position: [-1010, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const input = $json || {};
const guard = input.document_guard || {};
const fileName = String(input.file_name || guard.file_name || '');
const safeName = fileName.length > 512 || /[\\x00-\\x1f\\x7f]/.test(fileName) || fileName.includes('..') || /[\\\\/]/.test(fileName);
const labelAllowed = input.label_name === 'NEXUS_OPS_TEST';
const valid = guard.integrity_status === 'valid' && labelAllowed && !safeName;
const errorCode = !labelAllowed ? 'GMAIL_LABEL_NOT_ALLOWED' : (safeName ? 'UNSAFE_ATTACHMENT_FILENAME' : (guard.error_code || null));
return { json: { ...input, source: 'gmail_attachment', source_document_id: String(input.gmail_message_id || '') + ':' + String(input.provider_attachment_id || ''), file_name: fileName.slice(0, 512), mime_type: guard.mime_type || input.claimed_mime_type || '', size_bytes: Number(guard.size_bytes || 0), sha256: guard.sha256 || null, integrity_status: guard.integrity_status || 'invalid', signature_status: guard.integrity_status === 'valid' ? 'valid' : 'invalid', attachment_eligible: valid, attachment_error_code: errorCode, processing_status: valid ? 'queued' : 'rejected', attachment_limit: { max_bytes: Number(input.max_bytes || 10485760), max_pages: Number(input.max_pages || 20), max_attachments_per_message: 10 } }, binary: $binary };` },
    output: [{ source: 'gmail_attachment', source_document_id: 'synthetic-message-4c:attachment-0', file_name: 'invoice.pdf', mime_type: 'application/pdf', size_bytes: 1234, sha256: '0'.repeat(64), integrity_status: 'valid', signature_status: 'valid', attachment_eligible: true, processing_status: 'queued', gmail_message_id: 'synthetic-message-4c', gmail_thread_id: 'synthetic-thread-4c', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-0', correlation_id: 'gmail:synthetic-message-4c:attachment-0', received_at: '2026-11-29T10:00:00.000Z', max_bytes: '10485760', max_pages: '20' }],
  },
});

const persist = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Persist Gmail Attachment Intake', position: [-760, 0],
    parameters: {
      resource: 'database', operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.persist_gmail_attachment_intake($1::text,$2::text,$3::text,$4::text,$5::text,$6::text,$7::bigint,$8::text,$9::text,$10::text,$11::text,$12::text,$13::jsonb);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Prepare Gmail Attachment Intake").item.json.gmail_message_id, $("Prepare Gmail Attachment Intake").item.json.gmail_thread_id, $("Prepare Gmail Attachment Intake").item.json.label_name, $("Prepare Gmail Attachment Intake").item.json.provider_attachment_id, $("Prepare Gmail Attachment Intake").item.json.file_name, $("Prepare Gmail Attachment Intake").item.json.mime_type, $("Prepare Gmail Attachment Intake").item.json.size_bytes, $("Prepare Gmail Attachment Intake").item.json.sha256, $("Prepare Gmail Attachment Intake").item.json.signature_status, $("Prepare Gmail Attachment Intake").item.json.processing_status, $("Prepare Gmail Attachment Intake").item.json.correlation_id, $("Prepare Gmail Attachment Intake").item.json.attachment_error_code, JSON.stringify({ source: "gmail_attachment", received_at: $("Prepare Gmail Attachment Intake").item.json.received_at, page_count: $("Prepare Gmail Attachment Intake").item.json.document_guard?.page_count || null }) ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ gmail_attachment_id: 1, document_id: null, processing_status: 'queued', result: 'queued_for_invoice_processing', duplicate: false, retryable: false }],
  },
});

const mergePersistence = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Correlate Attachment Persistence', position: [-520, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const source = $('Prepare Gmail Attachment Intake').item.json || {};
const db = $json || {};
return { json: { ...source, attachment_record: { gmail_attachment_id: db.gmail_attachment_id || null, document_id: db.document_id || null, processing_status: db.processing_status || 'failed', result: db.result || (db.error ? 'database_failure' : 'unknown'), duplicate: db.duplicate === true, retryable: db.retryable === true } }, binary: $('Prepare Gmail Attachment Intake').item.binary };` },
    output: [{ source: 'gmail_attachment', source_document_id: 'synthetic-message-4c:attachment-0', file_name: 'invoice.pdf', mime_type: 'application/pdf', received_at: '2026-11-29T10:00:00.000Z', correlation_id: 'gmail:synthetic-message-4c:attachment-0', gmail_message_id: 'synthetic-message-4c', provider_attachment_id: 'attachment-0', pdf_base64: '', sha256: '0'.repeat(64), attachment_record: { gmail_attachment_id: 1, processing_status: 'queued', result: 'queued_for_invoice_processing', duplicate: false, retryable: false } }],
  },
});

const route = ifElse({
  version: 2.4,
  config: {
    name: 'Route Queued Gmail Attachment', position: [-280, 0],
    parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $json.attachment_record.processing_status }}'), rightValue: 'queued', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } },
    output: [{ processing_status: 'queued' }, { processing_status: 'rejected' }],
  },
});

const runInvoice = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Run Invoice Processing For Attachment', position: [-20, -120],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: 'mQY0O3HhkFk2mtfG' }, mode: 'once',
      workflowInputs: { mappingMode: 'defineBelow', value: {
        source: "={{ $('Correlate Attachment Persistence').item.json.source }}",
        source_document_id: "={{ $('Correlate Attachment Persistence').item.json.source_document_id }}",
        file_name: "={{ $('Correlate Attachment Persistence').item.json.file_name }}",
        mime_type: "={{ $('Correlate Attachment Persistence').item.json.mime_type }}",
        received_at: "={{ $('Correlate Attachment Persistence').item.json.received_at }}",
        pdf_base64: "={{ $('Correlate Attachment Persistence').item.json.pdf_base64 || '' }}",
      }, schema: [
        { id: 'source', displayName: 'source', required: true, type: 'string' },
        { id: 'source_document_id', displayName: 'source_document_id', required: true, type: 'string' },
        { id: 'file_name', displayName: 'file_name', required: true, type: 'string' },
        { id: 'mime_type', displayName: 'mime_type', required: true, type: 'string' },
        { id: 'received_at', displayName: 'received_at', required: true, type: 'string' },
        { id: 'pdf_base64', displayName: 'pdf_base64', required: true, type: 'string' },
      ] },
      options: { waitForSubWorkflow: true },
    },
    onError: 'continueRegularOutput',
    output: [{ schema_version: '4A', result: 'persisted', document_id: 1, invoice_id: 1, validation_status: 'valid', processing_status: 'validated', no_external_action: true }],
  },
});

const prepareCompletion = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Prepare Gmail Attachment Completion', position: [220, -120],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const source = $('Correlate Attachment Persistence').item.json || {};
const invoice = $json || {};
const status = invoice.result === 'database_failure' ? 'retryable' : (invoice.duplicate ? 'duplicate' : (invoice.validation_status === 'valid' && invoice.processing_status === 'validated' ? 'completed' : 'review'));
return { json: { gmail_attachment_id: source.attachment_record?.gmail_attachment_id || null, document_id: invoice.document_id || source.attachment_record?.document_id || null, completion_status: status, error_code: invoice.error_code || null, completion_metadata: { invoice_id: invoice.invoice_id || null, result: invoice.result || null, correlation_id: source.correlation_id } } };` },
    output: [{ gmail_attachment_id: 1, document_id: 1, completion_status: 'completed', completion_metadata: { invoice_id: 1 } }],
  },
});

const complete = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Complete Gmail Attachment Processing', position: [460, -120],
    parameters: {
      resource: 'database', operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.complete_gmail_attachment_processing($1::bigint,$2::bigint,$3::text,$4::text,$5::jsonb);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Prepare Gmail Attachment Completion").item.json.gmail_attachment_id, $("Prepare Gmail Attachment Completion").item.json.document_id, $("Prepare Gmail Attachment Completion").item.json.completion_status, $("Prepare Gmail Attachment Completion").item.json.error_code, JSON.stringify($("Prepare Gmail Attachment Completion").item.json.completion_metadata || {}) ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ gmail_attachment_id: 1, document_id: 1, processing_status: 'completed', result: 'completion_recorded' }],
  },
});

const completedOutcome = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Format Gmail Attachment Outcome', position: [700, -120],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const source = $('Correlate Attachment Persistence').item.json || {};
const invoice = $('Run Invoice Processing For Attachment').item.json || {};
const completion = $json || {};
return { json: { schema_version: '4C', result: completion.result || invoice.result || 'completion_recorded', gmail_attachment_id: completion.gmail_attachment_id || source.attachment_record?.gmail_attachment_id || null, document_id: completion.document_id || invoice.document_id || null, invoice_id: invoice.invoice_id || null, processing_status: completion.processing_status || 'completed', invoice_result: invoice.result || null, reconciliation_status: invoice.reconciliation_status || 'human_review_required', duplicate: invoice.duplicate === true || invoice.result === 'duplicate', correlation_id: source.correlation_id, gmail_message_id: source.gmail_message_id, provider_attachment_id: source.provider_attachment_id, sha256: source.sha256, pdf_base64: source.pdf_base64 || '', no_external_action: true } };` },
    output: [{ schema_version: '4C', result: 'completion_recorded', gmail_attachment_id: 1, document_id: 1, invoice_id: 1, processing_status: 'completed', reconciliation_status: 'matched', correlation_id: 'gmail:synthetic-message-4c:attachment-0', pdf_base64: '', duplicate: false, no_external_action: true }],
  },
});

const approval = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Run Invoice Approval Integration', position: [960, -120],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: 'RliG6pts2IH7Dmjq' }, mode: 'once',
      workflowInputs: { mappingMode: 'defineBelow', value: {
        invoice_id: "={{ $('Format Gmail Attachment Outcome').item.json.invoice_id }}",
        reconciliation_status: "={{ $('Format Gmail Attachment Outcome').item.json.reconciliation_status || 'human_review_required' }}",
        correlation_id: "={{ $('Format Gmail Attachment Outcome').item.json.correlation_id }}",
        mode: 'create', decision_state: '',
      }, schema: [
        { id: 'invoice_id', displayName: 'invoice_id', required: true, type: 'number' },
        { id: 'reconciliation_status', displayName: 'reconciliation_status', required: true, type: 'string' },
        { id: 'correlation_id', displayName: 'correlation_id', required: true, type: 'string' },
        { id: 'mode', displayName: 'mode', required: true, type: 'string' },
        { id: 'decision_state', displayName: 'decision_state', required: true, type: 'string' },
      ] },
      options: { waitForSubWorkflow: true },
    },
    output: [{ schema_version: '4D', invoice_id: 1, mode: 'create', result: 'created', no_external_action: true }],
  },
});

const rejectedOutcome = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Format Rejected Gmail Attachment', position: [20, 180],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const source = $json || {};
return { json: { schema_version: '4C', result: source.attachment_record?.result || 'rejected_attachment', gmail_attachment_id: source.attachment_record?.gmail_attachment_id || null, document_id: source.attachment_record?.document_id || null, invoice_id: null, processing_status: source.attachment_record?.processing_status || 'rejected', duplicate: source.attachment_record?.duplicate === true, correlation_id: source.correlation_id, gmail_message_id: source.gmail_message_id, provider_attachment_id: source.provider_attachment_id, sha256: source.sha256 || null, error_code: source.attachment_error_code || null, no_external_action: true } };` },
    output: [{ schema_version: '4C', result: 'rejected_attachment', processing_status: 'rejected', no_external_action: true }],
  },
});

const note = node({
  type: 'n8n-nodes-base.stickyNote', version: 1,
  config: { name: 'Phase 4C Attachment Safety Notes', position: [-1500, -380], parameters: { content: '## Phase 4C — Secure Gmail attachment handoff\n\nThe Execute Workflow Trigger is the reusable attachment boundary. The parent supplies a label-constrained Gmail message identity and one binary attachment. The guard verifies the PDF signature, SHA-256, size and page ceiling without logging contents. PostgreSQL records attachment-level and document-level idempotency, bounded retry state, correlation IDs and immutable audit events. Only a valid, non-duplicate PDF reaches Invoice Processing and its existing Reconciliation subworkflow. No Gmail mutation, notification, payment or external action is performed.', width: 720, height: 330, color: 5 } },
});

const attachmentPath = route
  .onTrue(runInvoice.to(prepareCompletion).to(complete).to(completedOutcome).to(approval))
  .onFalse(rejectedOutcome);

export default workflow('phase-4c-gmail-attachment-intake', 'NEXUS OPS | Gmail Attachment Intake')
  .add(receive)
  .to(materialize)
  .to(guard)
  .to(prepare)
  .to(persist)
  .to(mergePersistence)
  .to(attachmentPath)
  .add(note)
  .group('Attachment Intake Guard', [guard, prepare, persist, mergePersistence, route], { description: 'Validates the binary and durably records attachment identity, hash and retry state.' })
  .group('Invoice Handoff', [runInvoice, prepareCompletion, complete, completedOutcome, approval], { description: 'Calls the existing invoice processing and reconciliation chain, records the outcome and creates an idempotent approval/outbox entry.' });
