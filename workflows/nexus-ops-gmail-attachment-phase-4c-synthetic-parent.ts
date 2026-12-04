import { workflow, node, trigger, newCredential, expr } from '@n8n/workflow-sdk';

const manual = trigger({
  type: 'n8n-nodes-base.manualTrigger', version: 1,
  config: { name: 'Manual Synthetic Gmail Attachment Batch', position: [-1200, 0], parameters: {} },
  output: [{}],
});

const fixtureManifest = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Create Synthetic Gmail Attachment Manifest', position: [-980, 0],
    parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: `return [
  { json: { gmail_message_id: 'phase-4c-valid', gmail_thread_id: 'thread-valid', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-valid', file_name: 'invoice.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4c/unique-digital-invoice.pdf', correlation_id: 'gmail:phase-4c-valid:attachment-valid', received_at: '2026-11-29T10:00:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'valid_digital' } },
  { json: { gmail_message_id: 'phase-4c-scanned', gmail_thread_id: 'thread-scanned', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-scanned', file_name: 'scanned.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4a/scanned-invoice.pdf', correlation_id: 'gmail:phase-4c-scanned:attachment-scanned', received_at: '2026-11-29T10:01:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'scanned_pdf' } },
  { json: { gmail_message_id: 'phase-4c-multi', gmail_thread_id: 'thread-multi', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-0', file_name: 'invoice-a.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4c/unique-digital-invoice.pdf', correlation_id: 'gmail:phase-4c-multi:attachment-0', received_at: '2026-11-29T10:02:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'multiple_pdf_0' } },
  { json: { gmail_message_id: 'phase-4c-multi', gmail_thread_id: 'thread-multi', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-1', file_name: 'invoice-b.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4a/native-incorrect-total.pdf', correlation_id: 'gmail:phase-4c-multi:attachment-1', received_at: '2026-11-29T10:02:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'multiple_pdf_1' } },
  { json: { gmail_message_id: 'phase-4c-nonpdf', gmail_thread_id: 'thread-nonpdf', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-text', file_name: 'readme.txt', claimed_mime_type: 'text/plain', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4a/malformed.pdf', correlation_id: 'gmail:phase-4c-nonpdf:attachment-text', received_at: '2026-11-29T10:03:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'non_pdf' } },
  { json: { gmail_message_id: 'phase-4c-malformed', gmail_thread_id: 'thread-malformed', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-malformed', file_name: 'malformed.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4a/malformed.pdf', correlation_id: 'gmail:phase-4c-malformed:attachment-malformed', received_at: '2026-11-29T10:04:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'malformed_pdf' } },
  { json: { gmail_message_id: 'phase-4c-oversized', gmail_thread_id: 'thread-oversized', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-oversized', file_name: 'oversized.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4a/scanned-invoice.pdf', correlation_id: 'gmail:phase-4c-oversized:attachment-oversized', received_at: '2026-11-29T10:05:00.000Z', max_bytes: '100000', max_pages: '20', fixture_case: 'oversized_document' } },
  { json: { gmail_message_id: 'phase-4c-duplicate', gmail_thread_id: 'thread-duplicate', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-duplicate', file_name: 'duplicate.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4c/unique-digital-invoice.pdf', correlation_id: 'gmail:phase-4c-duplicate:attachment-duplicate', received_at: '2026-11-29T10:06:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'same_document_different_email' } },
  { json: { gmail_message_id: 'phase-4c-replay', gmail_thread_id: 'thread-replay', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-replay', file_name: 'replay.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4c/unique-digital-invoice.pdf', correlation_id: 'gmail:phase-4c-replay:attachment-replay', received_at: '2026-11-29T10:07:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'replayed_document' } },
  { json: { gmail_message_id: 'phase-4c-replay', gmail_thread_id: 'thread-replay', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-replay', file_name: 'replay.pdf', claimed_mime_type: 'application/pdf', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4a/native-digital-invoice.pdf', correlation_id: 'gmail:phase-4c-replay:attachment-replay', received_at: '2026-11-29T10:07:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'replayed_same_attachment' } },
  { json: { gmail_message_id: 'phase-4c-retrieval-failure', gmail_thread_id: 'thread-retrieval-failure', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-retrieval-failure', file_name: 'unavailable.pdf', claimed_mime_type: 'application/pdf', correlation_id: 'gmail:phase-4c-retrieval-failure:attachment-retrieval-failure', received_at: '2026-11-29T10:08:00.000Z', max_bytes: '10485760', max_pages: '20', fixture_case: 'retrieval_failure' } },
].map((item) => ({ json: { ...item.json, gmail_message_id: item.json.gmail_message_id + '-r4', gmail_thread_id: item.json.gmail_thread_id + '-r4', correlation_id: item.json.correlation_id + '-r4' } }));` },
    output: [{ gmail_message_id: 'phase-4c-valid', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4c/unique-digital-invoice.pdf', file_name: 'invoice.pdf', fixture_case: 'valid_digital' }],
  },
});

const readFixture = node({
  type: 'n8n-nodes-base.readWriteFile', version: 1.1,
  config: {
    name: 'Read Synthetic Gmail Attachment Fixture', position: [-740, 0],
    parameters: { operation: 'read', fileSelector: expr('{{ $json.fixture_path || \'/opt/nexus-ops/test-fixtures/phase-4a/malformed.pdf\' }}'), options: { dataPropertyName: 'data', literalBrackets: true } },
    output: [{ binary: { data: { mimeType: 'application/pdf', fileName: 'invoice.pdf' } }, gmail_message_id: 'phase-4c-valid', file_name: 'invoice.pdf', claimed_mime_type: 'application/pdf', fixture_case: 'valid_digital' }],
  },
});

const normalize = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Normalize Synthetic Gmail Binary', position: [-500, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const manifest = $('Create Synthetic Gmail Attachment Manifest').item.json || {};
if (manifest.fixture_case === 'retrieval_failure') return { json: { ...manifest, attachment_retrieval_status: 'failed', retrieval_error_code: 'GMAIL_ATTACHMENT_RETRIEVAL_FAILED' } };
const binary = $binary?.data ? { data: { ...$binary.data, fileName: manifest.file_name, mimeType: manifest.claimed_mime_type } } : undefined;
return { json: { ...manifest, attachment_retrieval_status: binary ? 'succeeded' : 'failed' }, ...(binary ? { binary } : {}) };` },
    output: [{ gmail_message_id: 'phase-4c-valid', gmail_thread_id: 'thread-valid', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-valid', file_name: 'invoice.pdf', claimed_mime_type: 'application/pdf', correlation_id: 'gmail:phase-4c-valid:attachment-valid', received_at: '2026-11-29T10:00:00.000Z', max_bytes: '10485760', max_pages: '20', attachment_retrieval_status: 'succeeded', attachment_retrieval_status_detail: 'synthetic' }],
  },
});

const runAttachment = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Run Gmail Attachment Intake', position: [-220, 0],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: 'FCYxU2nBBba7BxZR' }, mode: 'each',
      workflowInputs: { mappingMode: 'defineBelow', value: {
        gmail_message_id: "={{ $('Normalize Synthetic Gmail Binary').item.json.gmail_message_id }}",
        gmail_thread_id: "={{ $('Normalize Synthetic Gmail Binary').item.json.gmail_thread_id }}",
        label_name: "={{ $('Normalize Synthetic Gmail Binary').item.json.label_name }}",
        provider_attachment_id: "={{ $('Normalize Synthetic Gmail Binary').item.json.provider_attachment_id }}",
        file_name: "={{ $('Normalize Synthetic Gmail Binary').item.json.file_name }}",
        claimed_mime_type: "={{ $('Normalize Synthetic Gmail Binary').item.json.claimed_mime_type }}",
        correlation_id: "={{ $('Normalize Synthetic Gmail Binary').item.json.correlation_id }}",
        received_at: "={{ $('Normalize Synthetic Gmail Binary').item.json.received_at }}",
        max_bytes: "={{ $('Normalize Synthetic Gmail Binary').item.json.max_bytes || '10485760' }}",
        max_pages: "={{ $('Normalize Synthetic Gmail Binary').item.json.max_pages || '20' }}",
      }, schema: [
        { id: 'gmail_message_id', displayName: 'gmail_message_id', required: true, type: 'string' },
        { id: 'gmail_thread_id', displayName: 'gmail_thread_id', required: true, type: 'string' },
        { id: 'label_name', displayName: 'label_name', required: true, type: 'string' },
        { id: 'provider_attachment_id', displayName: 'provider_attachment_id', required: true, type: 'string' },
        { id: 'file_name', displayName: 'file_name', required: true, type: 'string' },
        { id: 'claimed_mime_type', displayName: 'claimed_mime_type', required: true, type: 'string' },
        { id: 'correlation_id', displayName: 'correlation_id', required: true, type: 'string' },
        { id: 'received_at', displayName: 'received_at', required: true, type: 'string' },
        { id: 'max_bytes', displayName: 'max_bytes', required: true, type: 'string' },
        { id: 'max_pages', displayName: 'max_pages', required: true, type: 'string' },
      ] },
      options: { waitForSubWorkflow: true },
    },
    output: [{ schema_version: '4C', result: 'completion_recorded', gmail_attachment_id: 1, document_id: 1, invoice_id: 1, processing_status: 'completed', duplicate: false, no_external_action: true }],
  },
});

const note = node({
  type: 'n8n-nodes-base.stickyNote', version: 1,
  config: { name: 'Phase 4C Synthetic Test Notes', position: [-1200, -320], parameters: { content: '## Phase 4C — Synthetic Gmail attachment parent\n\nThis manual-only harness creates Gmail-shaped metadata, reads only repository fixtures, preserves binary data into the actual attachment subworkflow, and never uses the Gmail credential. It covers valid digital/scanned PDFs, multiple attachments, non-PDF/malformed/oversized files, duplicate and replay identities, cross-email duplicate hashes, and a retrieval-failure item. It performs no Gmail mutation, payment, notification, or external action.', width: 720, height: 290, color: 5 } },
});

export default workflow('phase-4c-gmail-attachment-synthetic-parent', 'NEXUS OPS | Gmail Attachment Synthetic Parent')
  .add(manual)
  .to(fixtureManifest)
  .to(readFixture)
  .to(normalize)
  .to(runAttachment)
  .add(note)
  .group('Synthetic Gmail Payload', [fixtureManifest, readFixture, normalize], { description: 'Builds a bounded Gmail-shaped attachment batch from local fixtures and preserves binary data.' })
  .group('Native Attachment Handoff', [runAttachment], { description: 'Calls the production attachment boundary once per synthetic attachment.' });
