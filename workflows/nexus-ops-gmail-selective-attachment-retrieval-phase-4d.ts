import { workflow, node, trigger, ifElse, newCredential, expr } from '@n8n/workflow-sdk';

const receive = trigger({
  type: 'n8n-nodes-base.executeWorkflowTrigger', version: 1.3,
  config: {
    name: 'Receive Gmail Attachment Retrieval Request', position: [-1680, 0],
    parameters: {
      inputSource: 'workflowInputs',
      workflowInputs: { values: [
        { name: 'gmail_message_id', type: 'string' },
        { name: 'gmail_thread_id', type: 'string' },
        { name: 'label_name', type: 'string' },
        { name: 'label_id', type: 'string' },
        { name: 'mock_mode', type: 'boolean' },
        { name: 'mock_message', type: 'string' },
        { name: 'correlation_id', type: 'string' },
        { name: 'received_at', type: 'string' },
        { name: 'max_bytes', type: 'string' },
        { name: 'max_attachments', type: 'string' },
        { name: 'pdf_base64', type: 'string' },
      ] },
    },
    output: [{ gmail_message_id: 'phase-4d-message', gmail_thread_id: 'phase-4d-thread', label_name: 'NEXUS_OPS_TEST', label_id: 'Label_8285720738234938675', mock_mode: true, mock_message: '{}', correlation_id: 'gmail:phase-4d-message', received_at: '2026-11-29T10:00:00.000Z', max_bytes: '10485760', max_attachments: '10', pdf_base64: '' }],
  },
});

const normalize = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Normalize Selective Gmail Retrieval Request', position: [-1440, 0],
    parameters: {
      mode: 'runOnceForEachItem', language: 'javaScript',
      jsCode: `const input = $json || {};
const labelName = String(input.label_name || '').trim();
const messageId = String(input.gmail_message_id || '').trim();
const parsedMock = (() => { try { return typeof input.mock_message === 'string' ? JSON.parse(input.mock_message || '{}') : (input.mock_message || {}); } catch (_) { return {}; } })();
return { json: { schema_version: '4D', gmail_message_id: messageId, gmail_thread_id: String(input.gmail_thread_id || ''), label_name: labelName, label_id: String(input.label_id || ''), label_allowed: labelName === 'NEXUS_OPS_TEST', mock_mode: input.mock_mode === true, mock_message: parsedMock, pdf_base64: String(input.pdf_base64 || ''), correlation_id: String(input.correlation_id || ('gmail:' + messageId)), received_at: String(input.received_at || new Date().toISOString()), max_bytes: Math.max(1, Number(input.max_bytes || 10485760)), max_attachments: Math.max(1, Math.min(10, Number(input.max_attachments || 10))) } };`,
    },
    output: [{ schema_version: '4D', gmail_message_id: 'phase-4d-message', gmail_thread_id: 'phase-4d-thread', label_name: 'NEXUS_OPS_TEST', label_allowed: true, mock_mode: true, mock_message: {}, correlation_id: 'gmail:phase-4d-message', received_at: '2026-11-29T10:00:00.000Z', max_bytes: 10485760, max_attachments: 10 }],
  },
});

const routeMetadata = ifElse({
  version: 2.4,
  config: {
    name: 'Route Mocked or Gmail Metadata', position: [-1200, 0],
    parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr("{{ $('Normalize Selective Gmail Retrieval Request').item.json.mock_mode }}"), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } },
    output: [{ mock_mode: true }, { mock_mode: false }],
  },
});

const routeLabel = ifElse({
  version: 2.4,
  config: { name: 'Require Exact NEXUS_OPS_TEST Label', position: [-1260, -220], parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $json.label_allowed }}'), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } }, output: [{ label_allowed: true }, { label_allowed: false }] },
});

const rejectedLabel = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Reject Non-Test Gmail Label', position: [-960, -300], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `return { json: { schema_version: '4D', result: 'rejected_label', gmail_message_id: $json.gmail_message_id, correlation_id: $json.correlation_id, no_external_action: true } };` }, output: [{ schema_version: '4D', result: 'rejected_label', no_external_action: true }] },
});

const mockedMetadata = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Use Mock Gmail users.messages.get Response', position: [-960, -120],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `return { json: $('Normalize Selective Gmail Retrieval Request').item.json.mock_message || {} };` },
    output: [{ id: 'phase-4d-message', threadId: 'phase-4d-thread', labelIds: ['Label_8285720738234938675'], payload: { mimeType: 'multipart/mixed', parts: [] } }],
  },
});

const getMetadata = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: 'Get Gmail Message Metadata (users.messages.get)', position: [-960, 120],
    parameters: {
      method: 'GET',
      url: expr("{{ 'https://gmail.googleapis.com/gmail/v1/users/me/messages/' + $('Normalize Selective Gmail Retrieval Request').item.json.gmail_message_id + '?format=full' }}"),
      authentication: 'predefinedCredentialType', nodeCredentialType: 'gmailOAuth2',
      options: { response: { responseFormat: 'json', fullResponse: false, neverError: true } }, timeout: 15000,
    },
    credentials: { gmailOAuth2: newCredential('NEXUS OPS Gmail OAuth2') },
    onError: 'continueRegularOutput', output: [{ id: 'gmail-message-id', threadId: 'gmail-thread-id', payload: { parts: [] } }],
  },
});

const extractCandidates = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Extract Eligible Nested PDF Parts', position: [-640, 0],
    parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: `const source = $('Normalize Selective Gmail Retrieval Request').item.json || {};
if (!source.label_allowed) return [{ json: { should_retrieve: false, retrieval_action: 'rejected_label', retrieval_status: 'rejected', gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id, label_name: source.label_name, correlation_id: source.correlation_id } }];
const response = $input.first()?.json || {};
const apiError = response && typeof response === 'object' && (response.error || Number(response.statusCode || response.code) >= 400);
if (apiError) return [{ json: { should_retrieve: false, retrieval_action: 'retrieval_failed', retrieval_status: 'failed', gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id, label_name: source.label_name, correlation_id: source.correlation_id, metadata: { reason: 'gmail_metadata_request_failed', provider_error: String(response.error?.status || response.error?.code || response.statusCode || response.code || 'provider_error').slice(0, 120) } } }];
const message = source.mock_mode ? (source.mock_message || {}) : (response.body || response);
if (!source.mock_mode && message.id !== source.gmail_message_id) return [{ json: {
  should_retrieve: false, retrieval_action: 'retrieval_failed', retrieval_status: 'failed',
  gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id,
  label_name: source.label_name, correlation_id: source.correlation_id,
  metadata: { reason: 'gmail_metadata_message_mismatch' },
} }];
if (!source.mock_mode && (!Array.isArray(message.labelIds) || !message.labelIds.includes('Label_8285720738234938675'))) return [{ json: {
  should_retrieve: false, retrieval_action: 'rejected_label', retrieval_status: 'rejected',
  gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id,
  label_name: source.label_name, correlation_id: source.correlation_id,
  metadata: { reason: 'gmail_test_label_missing_on_message' },
} }];
if (!message || typeof message !== 'object' || !message.payload || typeof message.payload !== 'object') return [{ json: { should_retrieve: false, retrieval_action: 'retrieval_failed', retrieval_status: 'failed', gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id, label_name: source.label_name, correlation_id: source.correlation_id, metadata: { reason: 'gmail_metadata_missing_payload', attachment_discovery: 'unknown' } } }];
const parts = [];
const visit = (part, path) => { if (!part || typeof part !== 'object') return; const body = part.body && typeof part.body === 'object' ? part.body : {}; const name = String(part.filename || '').trim(); const mime = String(part.mimeType || '').trim().toLowerCase(); if (name || mime === 'application/pdf' || body.attachmentId || body.data) parts.push({ part, path }); if (Array.isArray(part.parts)) part.parts.forEach((child, index) => visit(child, path + '.' + index)); };
visit(message.payload || message, '0');
const output = []; let accepted = 0;
for (const entry of parts) {
  const part = entry.part; const body = part.body && typeof part.body === 'object' ? part.body : {};
  const name = String(part.filename || ''); const mime = String(part.mimeType || '').toLowerCase(); const declared = Number.isFinite(Number(body.size)) ? Number(body.size) : null;
  const isPdf = mime === 'application/pdf' && /\\.pdf$/i.test(name);
  const inline = typeof body.data === 'string' && body.data.length > 0;
  const remoteId = String(body.attachmentId || (inline ? 'inline:' + entry.path + ':' + name : '')).trim();
  if (!isPdf || accepted >= source.max_attachments) { output.push({ json: { should_retrieve: false, retrieval_action: 'skipped_unrelated', retrieval_status: 'skipped', gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id, label_name: source.label_name, provider_attachment_id: remoteId || null, file_name: name.slice(0, 512), claimed_mime_type: mime, declared_size_bytes: declared, correlation_id: source.correlation_id + ':part:' + entry.path, metadata: { reason: !isPdf ? 'not_pdf' : 'message_attachment_limit' } } }); continue; }
  if (declared !== null && declared > source.max_bytes) { output.push({ json: { should_retrieve: false, retrieval_action: 'rejected_declared_size', retrieval_status: 'rejected', gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id, label_name: source.label_name, provider_attachment_id: remoteId || null, file_name: name.slice(0, 512), claimed_mime_type: mime, declared_size_bytes: declared, correlation_id: source.correlation_id + ':part:' + entry.path, metadata: { max_bytes: source.max_bytes } } }); continue; }
  accepted += 1; output.push({ json: { should_retrieve: true, retrieval_action: inline ? 'inline_used' : 'candidate_accepted', retrieval_status: 'accepted', gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id, label_name: source.label_name, provider_attachment_id: remoteId, file_name: name.slice(0, 512), claimed_mime_type: mime, declared_size_bytes: declared, inline_data: inline ? body.data : null, mock_attachment_data: inline ? null : (source.mock_mode ? String(body.data || '') : null), correlation_id: source.correlation_id + ':part:' + entry.path, metadata: { part_path: entry.path, nested: entry.path.includes('.'), attachment_id_present: Boolean(body.attachmentId) } } });
}
return output.length ? output : [{ json: { should_retrieve: false, retrieval_action: 'metadata_inspected', retrieval_status: 'accepted', gmail_message_id: source.gmail_message_id, gmail_thread_id: source.gmail_thread_id, label_name: source.label_name, correlation_id: source.correlation_id, metadata: { reason: 'confirmed_no_eligible_pdf_parts', attachment_discovery: 'confirmed' } } }];` },
    output: [{ should_retrieve: true, retrieval_action: 'candidate_accepted', retrieval_status: 'accepted', gmail_message_id: 'phase-4d-message', provider_attachment_id: 'attachment-0', file_name: 'invoice.pdf', claimed_mime_type: 'application/pdf', correlation_id: 'gmail:phase-4d-message:part:0.0', metadata: { nested: true } }],
  },
});

const recordCandidate = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Record Gmail Part Selection Telemetry', position: [-360, 0],
    parameters: { resource: 'database', operation: 'executeQuery', query: 'SELECT nexus_ops.record_gmail_attachment_retrieval_event($1::text,$2::text,$3::text,$4::text,$5::text,$6::text,$7::bigint,$8::text,$9::text,$10::text,$11::jsonb) AS retrieval_event_id;', options: { queryBatching: 'single', queryReplacement: expr('{{ [ $json.gmail_message_id, $json.gmail_thread_id, $json.label_name, $json.provider_attachment_id, $json.file_name, $json.claimed_mime_type, $json.declared_size_bytes, $json.retrieval_action, $json.retrieval_status, $json.correlation_id, JSON.stringify($json.metadata || {}) ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false } },
    onError: 'continueRegularOutput', credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') }, output: [{ retrieval_event_id: 1 }],
  },
});

const correlateCandidate = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Correlate Gmail Part Selection', position: [-220, 0], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const source = $('Extract Eligible Nested PDF Parts').item.json || {}; return { json: { ...source, candidate_telemetry_recorded: Boolean($json.retrieval_event_id) } };` }, output: [{ should_retrieve: true, retrieval_action: 'candidate_accepted', provider_attachment_id: 'attachment-0', inline_data: null, candidate_telemetry_recorded: true }] },
});

const eligible = ifElse({
  version: 2.4,
  config: { name: 'Retrieve Only Accepted PDF Parts', position: [-100, 0], parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $json.should_retrieve }}'), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } }, output: [{ should_retrieve: true }, { should_retrieve: false }] },
});

const routeInline = ifElse({
  version: 2.4,
  config: { name: 'Use Inline Data When Present', position: [140, -120], parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr("{{ Boolean($(\"Correlate Gmail Part Selection\").item.json.inline_data) }}"), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } }, output: [{ inline: true }, { inline: false }] },
});

const useInline = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Prepare Inline Gmail PDF Data', position: [380, -220], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `return { json: { ...$json, attachment_api_response: { data: $json.inline_data } } };` }, output: [{ retrieval_api_status: 'inline' }] },
});

const routeMockAttachment = ifElse({
  version: 2.4,
  config: { name: 'Route Mock or Gmail Attachment API', position: [380, 0], parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr("{{ $('Normalize Selective Gmail Retrieval Request').item.json.mock_mode }}"), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } }, output: [{ mock_mode: true }, { mock_mode: false }] },
});

const useMockAttachment = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Use Mock Gmail users.messages.attachments.get Response', position: [620, -20], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `return { json: { ...$json, attachment_api_response: { data: $json.mock_attachment_data || $json.inline_data || $('Normalize Selective Gmail Retrieval Request').item.json.pdf_base64 || '' } } };` }, output: [{ attachment_api_response: { data: 'JVBERi0xLjQ=' } }] },
});

const getAttachment = node({
  type: 'n8n-nodes-base.httpRequest', version: 4.5,
  config: {
    name: 'Get Gmail Attachment Part (users.messages.attachments.get)', position: [620, 220],
    parameters: { method: 'GET', url: expr("{{ 'https://gmail.googleapis.com/gmail/v1/users/me/messages/' + $json.gmail_message_id + '/attachments/' + $json.provider_attachment_id }}"), authentication: 'predefinedCredentialType', nodeCredentialType: 'gmailOAuth2', options: { response: { responseFormat: 'json', fullResponse: false, neverError: true } }, timeout: 15000 },
    credentials: { gmailOAuth2: newCredential('NEXUS OPS Gmail OAuth2') }, onError: 'continueRegularOutput', output: [{ data: 'JVBERi0xLjQ=' }],
  },
});

const decode = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Decode and Validate Gmail Attachment Bytes', position: [900, 0], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const source = $('Extract Eligible Nested PDF Parts').item.json || {};
const response = $json.attachment_api_response || $json || {}; const apiError = response && typeof response === 'object' && (response.error || Number(response.statusCode || response.code) >= 400); const encoded = String(response.data || '').replace(/-/g, '+').replace(/_/g, '/');
let buffer = null; try { buffer = encoded ? Buffer.from(encoded, 'base64') : null; } catch (_) { buffer = null; }
const maxBytes = Number($('Normalize Selective Gmail Retrieval Request').item.json.max_bytes || 10485760); const signature = buffer ? buffer.subarray(0, 5).toString('ascii') : '';
const valid = Boolean(!apiError && buffer && buffer.length > 0 && buffer.length <= maxBytes && signature === '%PDF-');
const status = valid ? 'retrieved' : (buffer && buffer.length > maxBytes ? 'rejected' : 'failed');
return { json: { ...source, pdf_base64: valid ? buffer.toString('base64') : '', retrieval_status: status, retrieval_action: valid ? 'retrieved' : (status === 'rejected' ? 'rejected_signature' : 'retrieval_failed'), decoded_size_bytes: buffer ? buffer.length : 0, signature_status: signature === '%PDF-' ? 'valid' : 'invalid', retrieval_metadata: { max_bytes: maxBytes, signature, api_data_present: Boolean(encoded) } }, ...(valid ? { binary: { data: { data: buffer.toString('base64'), fileName: source.file_name, mimeType: 'application/pdf' } } } : {}) };` }, output: [{ gmail_message_id: 'phase-4d-message', gmail_thread_id: 'phase-4d-thread', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-0', file_name: 'invoice.pdf', claimed_mime_type: 'application/pdf', correlation_id: 'gmail:phase-4d-message:part:0', retrieval_status: 'retrieved', retrieval_action: 'retrieved', decoded_size_bytes: 1234, signature_status: 'valid', pdf_base64: 'JVBERi0xLjQ=' }] },
});

const recordResult = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: { name: 'Record Gmail Retrieval Result', position: [1160, 0], parameters: { resource: 'database', operation: 'executeQuery', query: 'SELECT nexus_ops.record_gmail_attachment_retrieval_event($1::text,$2::text,$3::text,$4::text,$5::text,$6::text,$7::bigint,$8::text,$9::text,$10::text,$11::jsonb) AS retrieval_event_id;', options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Decode and Validate Gmail Attachment Bytes").item.json.gmail_message_id, $("Decode and Validate Gmail Attachment Bytes").item.json.gmail_thread_id, $("Decode and Validate Gmail Attachment Bytes").item.json.label_name, $("Decode and Validate Gmail Attachment Bytes").item.json.provider_attachment_id, $("Decode and Validate Gmail Attachment Bytes").item.json.file_name, $("Decode and Validate Gmail Attachment Bytes").item.json.claimed_mime_type, $("Decode and Validate Gmail Attachment Bytes").item.json.decoded_size_bytes, $("Decode and Validate Gmail Attachment Bytes").item.json.retrieval_action, $("Decode and Validate Gmail Attachment Bytes").item.json.retrieval_status === "retrieved" ? "accepted" : ($("Decode and Validate Gmail Attachment Bytes").item.json.retrieval_status === "rejected" ? "rejected" : "failed"), $("Decode and Validate Gmail Attachment Bytes").item.json.correlation_id, JSON.stringify($("Decode and Validate Gmail Attachment Bytes").item.json.retrieval_metadata || {}) ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false } }, onError: 'continueRegularOutput', credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') }, output: [{ retrieval_event_id: 2 }] },
});

const routeBinary = ifElse({ version: 2.4, config: { name: 'Route Validated Retrieved PDF', position: [1420, 0], parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $("Decode and Validate Gmail Attachment Bytes").item.json.retrieval_status }}'), rightValue: 'retrieved', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } }, output: [{ retrieval_status: 'retrieved' }, { retrieval_status: 'failed' }] } });

const runIntake = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: { name: 'Run Existing Gmail Attachment Intake', position: [1680, -120], parameters: { source: 'database', workflowId: { __rl: true, mode: 'id', value: 'FCYxU2nBBba7BxZR' }, mode: 'each', workflowInputs: { mappingMode: 'defineBelow', value: { gmail_message_id: "={{ $('Decode and Validate Gmail Attachment Bytes').item.json.gmail_message_id }}", gmail_thread_id: "={{ $('Decode and Validate Gmail Attachment Bytes').item.json.gmail_thread_id }}", label_name: "={{ $('Decode and Validate Gmail Attachment Bytes').item.json.label_name }}", provider_attachment_id: "={{ $('Decode and Validate Gmail Attachment Bytes').item.json.provider_attachment_id }}", file_name: "={{ $('Decode and Validate Gmail Attachment Bytes').item.json.file_name }}", claimed_mime_type: "={{ $('Decode and Validate Gmail Attachment Bytes').item.json.claimed_mime_type }}", correlation_id: "={{ $('Decode and Validate Gmail Attachment Bytes').item.json.correlation_id }}", received_at: "={{ $('Normalize Selective Gmail Retrieval Request').item.json.received_at }}", max_bytes: "={{ String($('Normalize Selective Gmail Retrieval Request').item.json.max_bytes) }}", max_pages: '20', pdf_base64: "={{ $('Decode and Validate Gmail Attachment Bytes').item.json.pdf_base64 }}" }, schema: [{ id: 'gmail_message_id', displayName: 'gmail_message_id', required: true, type: 'string' }, { id: 'gmail_thread_id', displayName: 'gmail_thread_id', required: true, type: 'string' }, { id: 'label_name', displayName: 'label_name', required: true, type: 'string' }, { id: 'provider_attachment_id', displayName: 'provider_attachment_id', required: true, type: 'string' }, { id: 'file_name', displayName: 'file_name', required: true, type: 'string' }, { id: 'claimed_mime_type', displayName: 'claimed_mime_type', required: true, type: 'string' }, { id: 'correlation_id', displayName: 'correlation_id', required: true, type: 'string' }, { id: 'received_at', displayName: 'received_at', required: true, type: 'string' }, { id: 'max_bytes', displayName: 'max_bytes', required: true, type: 'string' }, { id: 'max_pages', displayName: 'max_pages', required: true, type: 'string' }, { id: 'pdf_base64', displayName: 'pdf_base64', required: true, type: 'string' }] }, options: { waitForSubWorkflow: true } }, onError: 'continueRegularOutput', output: [{ schema_version: '4C', result: 'completion_recorded', invoice_id: 1, reconciliation_status: 'matched', no_external_action: true }] },
});

const skipped = node({ type: 'n8n-nodes-base.code', version: 2, config: { name: 'Format Skipped Gmail Part', position: [260, 220], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `return { json: { schema_version: '4D', result: $json.retrieval_action || 'skipped_unrelated', gmail_message_id: $json.gmail_message_id, provider_attachment_id: $json.provider_attachment_id || null, correlation_id: $json.correlation_id, attachment_present: Boolean($json.file_name || ($json.provider_attachment_id && !['text/plain', 'text/html'].includes($json.claimed_mime_type))), no_external_action: true } };` }, output: [{ schema_version: '4D', result: 'skipped_unrelated', no_external_action: true }] } });
const rejected = node({ type: 'n8n-nodes-base.code', version: 2, config: { name: 'Format Rejected Gmail Retrieval', position: [1680, 180], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const source = $('Decode and Validate Gmail Attachment Bytes').item.json || {}; return { json: { schema_version: '4D', result: source.retrieval_action || 'retrieval_failed', gmail_message_id: source.gmail_message_id, provider_attachment_id: source.provider_attachment_id, correlation_id: source.correlation_id, decoded_size_bytes: source.decoded_size_bytes || 0, no_external_action: true } };` }, output: [{ schema_version: '4D', result: 'retrieval_failed', no_external_action: true }] } });
const finalize = node({ type: 'n8n-nodes-base.code', version: 2, config: { name: 'Finalize Gmail Retrieval Event Envelope', position: [1940, 0], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const value = $json || {}; return { json: { ...value, schema_version: value.schema_version || '4E.1', event_envelope: { gmail_message_id: value.gmail_message_id || null, provider_attachment_id: value.provider_attachment_id || null, correlation_id: value.correlation_id || null, processing_outcome: value.result || value.retrieval_action || value.retrieval_status || 'unknown', durability_status: value.no_external_action === true ? 'recorded' : 'unknown' }, no_external_action: true } };` }, output: [{ schema_version: '4E.1', result: 'retrieved', no_external_action: true }] } });

const attachmentApiPath = routeMockAttachment.onTrue(useMockAttachment).onFalse(getAttachment).to(decode);
const inlinePath = routeInline.onTrue(useInline.to(decode)).onFalse(attachmentApiPath);
const retrievedPath = routeBinary.onTrue(runIntake.to(finalize)).onFalse(rejected.to(finalize));
decode.to(recordResult).to(retrievedPath);
const candidatePath = eligible.onTrue(inlinePath).onFalse(skipped.to(finalize));
const metadataPath = routeMetadata.onTrue(mockedMetadata).onFalse(getMetadata).to(extractCandidates).to(recordCandidate).to(correlateCandidate).to(candidatePath);
const labelPath = routeLabel.onTrue(metadataPath).onFalse(rejectedLabel);

export default workflow('phase-4d-gmail-selective-attachment-retrieval', 'NEXUS OPS | Gmail Selective Attachment Retrieval')
  .add(receive).to(normalize).to(labelPath);
