import { workflow, node, trigger, newCredential, expr } from '@n8n/workflow-sdk';

const manual = trigger({
  type: 'n8n-nodes-base.manualTrigger', version: 1,
  config: { name: 'Manual Phase 4D Synthetic Gmail Batch', position: [-1200, 0], parameters: {} },
  output: [{}],
});

const manifest = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Create Phase 4D.1 Fresh Invoice Attachment Manifest', position: [-980, 0],
    parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: `return [
  { json: { fixture_case: 'matched_table', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-r3-matched-table.pdf', file_name: 'phase-4d1-r3-matched-table.pdf', gmail_message_id: 'phase-4d1-r3-matched-table-message-v1', gmail_thread_id: 'phase-4d1-r3-matched-table-thread-v1', provider_attachment_id: 'phase-4d1-r3-matched-table-attachment-v1', correlation_id: 'gmail:phase-4d1-r3-matched-table-message-v1' } },
  { json: { fixture_case: 'discrepancy_table', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-r3-discrepant-table.pdf', file_name: 'phase-4d1-r3-discrepant-table.pdf', gmail_message_id: 'phase-4d1-r3-discrepancy-table-message-v1', gmail_thread_id: 'phase-4d1-r3-discrepancy-table-thread-v1', provider_attachment_id: 'phase-4d1-r3-discrepancy-table-attachment-v1', correlation_id: 'gmail:phase-4d1-r3-discrepancy-table-message-v1' } },
  { json: { fixture_case: 'matched_multiline', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-r3-matched-multiline.pdf', file_name: 'phase-4d1-r3-matched-multiline.pdf', gmail_message_id: 'phase-4d1-r3-matched-multiline-message-v1', gmail_thread_id: 'phase-4d1-r3-matched-multiline-thread-v1', provider_attachment_id: 'phase-4d1-r3-matched-multiline-attachment-v1', correlation_id: 'gmail:phase-4d1-r3-matched-multiline-message-v1' } },
  { json: { fixture_case: 'metadata_missing', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-r3-matched-table.pdf', file_name: 'metadata-missing.pdf', gmail_message_id: 'phase-4e1-metadata-missing-message-v1', gmail_thread_id: 'phase-4e1-metadata-missing-thread-v1', provider_attachment_id: 'metadata-missing-attachment-v1', correlation_id: 'gmail:phase-4e1-metadata-missing-message-v1' } },
  { json: { fixture_case: 'provider_metadata_error', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-r3-matched-table.pdf', file_name: 'provider-error.pdf', gmail_message_id: 'phase-4e1-provider-error-message-v1', gmail_thread_id: 'phase-4e1-provider-error-thread-v1', provider_attachment_id: 'provider-error-attachment-v1', correlation_id: 'gmail:phase-4e1-provider-error-message-v1' } },
  { json: { fixture_case: 'confirmed_no_invoice_attachment', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-r3-matched-table.pdf', file_name: 'no-invoice-attachment.pdf', gmail_message_id: 'phase-4e1-no-invoice-message-v1', gmail_thread_id: 'phase-4e1-no-invoice-thread-v1', provider_attachment_id: 'no-invoice-attachment-v1', correlation_id: 'gmail:phase-4e1-no-invoice-message-v1' } },
  { json: { fixture_case: 'unauthorized_label', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-r3-matched-table.pdf', file_name: 'unauthorized.pdf', gmail_message_id: 'phase-4e1-unauthorized-message-v1', gmail_thread_id: 'phase-4e1-unauthorized-thread-v1', provider_attachment_id: 'unauthorized-attachment-v1', correlation_id: 'gmail:phase-4e1-unauthorized-message-v1' } },
].map((item) => ({ json: { ...item.json, label_name: 'NEXUS_OPS_TEST', label_id: 'Label_8285720738234938675', received_at: '2026-11-29T16:00:00.000Z', max_bytes: '10485760', max_attachments: '10' } }));` },
    output: [{ fixture_case: 'matched_table', fixture_path: '/opt/nexus-ops/test-fixtures/phase-4d-1/phase-4d1-matched-table.pdf', file_name: 'phase-4d1-matched-table.pdf', gmail_message_id: 'phase-4d1-matched-table-message-v1', label_name: 'NEXUS_OPS_TEST' }],
  },
});

const readPdf = node({
  type: 'n8n-nodes-base.readWriteFile', version: 1.1,
  config: { name: 'Read Phase 4D Synthetic Invoice PDF', position: [-720, 0], parameters: { operation: 'read', fileSelector: expr('{{ $json.fixture_path }}'), options: { dataPropertyName: 'data', literalBrackets: true } }, output: [{ binary: { data: { mimeType: 'application/pdf', fileName: 'phase-4d-matched-invoice.pdf' } }, fixture_case: 'matched', gmail_message_id: 'phase-4d-matched-message' }] },
});

const encodePdf = node({
  type: 'n8n-nodes-base.extractFromFile', version: 1.2,
  config: { name: 'Encode PDF For Mock Gmail API', position: [-580, 0], parameters: { operation: 'binaryToPropery', binaryPropertyName: 'data', destinationKey: 'pdf_base64', keepSource: 'both', options: { encoding: 'base64' } }, output: [{ fixture_case: 'matched', gmail_message_id: 'phase-4d-matched-message', pdf_base64: 'JVBERi0xLjQK' }] },
});

const buildMockResponse = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Build Mock Gmail API Responses', position: [-440, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const fixture = $('Create Phase 4D.1 Fresh Invoice Attachment Manifest').item.json || {}; const encoded = String($json.pdf_base64 || ''); const declared = Math.floor(encoded.length * 0.75); const labelName = fixture.fixture_case === 'unauthorized_label' ? 'NOT_NEXUS_OPS_TEST' : fixture.label_name; const message = fixture.fixture_case === 'metadata_missing' ? { id: fixture.gmail_message_id, threadId: fixture.gmail_thread_id, labelIds: ['Label_8285720738234938675'] } : fixture.fixture_case === 'provider_metadata_error' ? { error: { status: 'UNAVAILABLE', message: 'mock provider failure' } } : fixture.fixture_case === 'confirmed_no_invoice_attachment' ? { id: fixture.gmail_message_id, threadId: fixture.gmail_thread_id, labelIds: ['Label_8285720738234938675'], payload: { mimeType: 'text/plain', body: {} } } : { id: fixture.gmail_message_id, threadId: fixture.gmail_thread_id, labelIds: labelName === 'NEXUS_OPS_TEST' ? ['Label_8285720738234938675'] : [], payload: { mimeType: 'multipart/mixed', parts: [ { filename: 'not-an-invoice.txt', mimeType: 'text/plain', body: { size: 32, attachmentId: 'unrelated-text' } }, { mimeType: 'multipart/mixed', parts: [ { filename: fixture.file_name, mimeType: 'application/pdf', body: { size: declared, attachmentId: fixture.provider_attachment_id } }, { filename: 'image.png', mimeType: 'image/png', body: { size: 88, attachmentId: 'unrelated-image' } } ] } ] } }; return { json: { ...fixture, label_name: labelName, pdf_base64: encoded, mock_mode: true, mock_message: message, mock_candidate_count: message.payload ? 1 : 0 } };` },
    output: [{ fixture_case: 'matched', gmail_message_id: 'phase-4d-matched-message', gmail_thread_id: 'phase-4d-matched-thread', label_name: 'NEXUS_OPS_TEST', label_id: 'Label_8285720738234938675', mock_mode: true, mock_candidate_count: 1, correlation_id: 'gmail:phase-4d-matched-message', received_at: '2026-11-29T16:00:00.000Z', max_bytes: '10485760', max_attachments: '10', pdf_base64: 'JVBERi0xLjQ=', mock_message: { payload: { parts: [] } } }],
  },
});

const runSelectiveRetrieval = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Run Selective Gmail Retrieval Subworkflow', position: [-100, 0],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: 'BAo8zWQICmtRR0P3' }, mode: 'each',
      workflowInputs: { mappingMode: 'defineBelow', value: {
        gmail_message_id: "={{ $('Build Mock Gmail API Responses').item.json.gmail_message_id }}",
        gmail_thread_id: "={{ $('Build Mock Gmail API Responses').item.json.gmail_thread_id }}",
        label_name: "={{ $('Build Mock Gmail API Responses').item.json.label_name }}",
        label_id: "={{ $('Build Mock Gmail API Responses').item.json.label_id }}",
        mock_mode: "={{ $('Build Mock Gmail API Responses').item.json.mock_mode }}",
        mock_message: "={{ JSON.stringify($('Build Mock Gmail API Responses').item.json.mock_message) }}",
        correlation_id: "={{ $('Build Mock Gmail API Responses').item.json.correlation_id }}",
        received_at: "={{ $('Build Mock Gmail API Responses').item.json.received_at }}",
        max_bytes: "={{ $('Build Mock Gmail API Responses').item.json.max_bytes }}",
        max_attachments: "={{ $('Build Mock Gmail API Responses').item.json.max_attachments }}",
        pdf_base64: "={{ $('Build Mock Gmail API Responses').item.json.pdf_base64 }}",
      }, schema: [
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
      ] }, options: { waitForSubWorkflow: true },
    },
    output: [{ schema_version: '4D', result: 'completion_recorded', invoice_id: 1, reconciliation_status: 'matched', no_external_action: true }],
  },
});

const summarize = node({ type: 'n8n-nodes-base.code', version: 2, config: { name: 'Summarize Phase 4D Synthetic Results', position: [180, 0], parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: `return $input.all().map((item) => ({ json: { ...item.json, synthetic_test: true, no_external_action: true } }));` }, output: [{ synthetic_test: true, no_external_action: true }] } });

export default workflow('phase-4d-gmail-selective-attachment-synthetic-parent', 'NEXUS OPS | Gmail Selective Attachment Synthetic Parent')
  .add(manual).to(manifest).to(readPdf).to(encodePdf).to(buildMockResponse).to(runSelectiveRetrieval).to(summarize);
