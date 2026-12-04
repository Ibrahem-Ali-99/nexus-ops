import { workflow, node, trigger, newCredential, expr } from '@n8n/workflow-sdk';

const gmailTrigger = trigger({
  type: 'n8n-nodes-base.gmailTrigger', version: 1.4,
  config: {
    name: 'Gmail Trigger', position: [-980, 0],
    parameters: {
      pollTimes: { item: [{ mode: 'everyX', value: 5, unit: 'minutes' }] },
      authentication: 'oAuth2', event: 'messageReceived', simple: false, maxResults: 10,
      filters: { q: '-label:NEXUS_OPS_HANDLED -in:spam -in:trash', readStatus: 'both', includeSpamTrash: false, includeDrafts: false, labelIds: ['Label_8285720738234938675'] },
      options: { downloadAttachments: false },
    },
    credentials: { gmailOAuth2: newCredential('NEXUS OPS Gmail OAuth2') },
  },
});

const adapter = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Normalize Gmail Message Adapter', position: [-680, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const input = $json || {};
const textValue = (value) => typeof value === 'string' ? value.trim() : '';
const headers = input.headers && typeof input.headers === 'object' ? input.headers : {};
const header = (name) => { const key = Object.keys(headers).find((candidate) => candidate.toLowerCase() === name.toLowerCase()); return key ? headers[key] : ''; };
const parseAddress = (value) => { const source = textValue(value); const match = source.match(/<([^<>]+)>/); return textValue(match ? match[1] : source).toLowerCase(); };
const plainBody = textValue(input.text || input.textPlain || input.body_text);
const htmlBody = textValue(input.html || input.htmlBody || input.body_html);
const body = plainBody || htmlBody.replace(/<[^>]+>/g, ' ').replace(/\\s+/g, ' ').trim();
const messageId = textValue(input.id || input.messageId || header('message-id'));
const dateValue = input.date || input.received_at || input.internalDate || header('date');
const parsedDate = typeof dateValue === 'number' || /^\\d+$/.test(String(dateValue)) ? new Date(Number(dateValue)) : new Date(dateValue);
const receivedAt = Number.isNaN(parsedDate.getTime()) ? textValue(dateValue) : parsedDate.toISOString();
const names = [];
const visit = (value) => { if (!value || typeof value !== 'object') return; if (Array.isArray(value)) return value.forEach(visit); const name = textValue(value.filename || value.name); if (name) names.push(name); if (Array.isArray(value.parts)) value.parts.forEach(visit); };
visit(input.attachments); visit(input.parts); visit(input.payload);
const labelIds = Array.isArray(input.labelIds) ? input.labelIds.map(textValue) : [];
const labelAllowed = labelIds.includes('Label_8285720738234938675') || textValue(input.label_name) === 'NEXUS_OPS_TEST';
const uniqueNames = [...new Set(names)];
const metadataPresent = ['attachments', 'parts', 'payload'].some((key) => Object.prototype.hasOwnProperty.call(input, key));
const attachmentDiscoveryStatus = metadataPresent ? (uniqueNames.length > 0 ? 'confirmed_present' : 'confirmed_none') : 'unknown_requires_api_discovery';
return { json: { schema_version: '4E.1', source: 'gmail', provider: 'gmail', message_id: messageId, provider_message_id: messageId, thread_id: textValue(input.threadId || input.thread_id), sender: parseAddress(input.from?.value?.[0]?.address || input.from || input.From || header('from')), subject: textValue(input.subject || input.Subject || header('subject')), body, received_at: receivedAt, has_attachments: uniqueNames.length > 0, label_name: labelAllowed ? 'NEXUS_OPS_TEST' : '', label_allowed: labelAllowed, attachment_metadata: { has_attachments: uniqueNames.length > 0, count: uniqueNames.length, names: uniqueNames, discovery_status: attachmentDiscoveryStatus }, attachment_discovery_status: attachmentDiscoveryStatus, attachment_contents_downloaded: false, adapter_contract: 'nexus_ops.email.v1', source_mutation: 'none' }, binary: $binary };` },
    output: [{ schema_version: '4C', source: 'gmail', message_id: 'gmail-message-id', provider_message_id: 'gmail-message-id', thread_id: 'gmail-thread-id', sender: 'sender@example.com', subject: 'subject', body: 'body', received_at: '2026-11-29T10:30:00.000Z', has_attachments: false, label_name: 'NEXUS_OPS_TEST', label_allowed: true, attachment_contents_downloaded: false, source_mutation: 'none' }],
  },
});

const runIntake = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Run Normalized Email Intake', position: [-340, 0],
    parameters: { source: 'database', workflowId: { __rl: true, mode: 'id', value: 'I724WXSqjLtgj8KI' }, mode: 'once', workflowInputs: { mappingMode: 'defineBelow', value: { message_id: "={{ $('Normalize Gmail Message Adapter').item.json.message_id }}", sender: "={{ $('Normalize Gmail Message Adapter').item.json.sender }}", subject: "={{ $('Normalize Gmail Message Adapter').item.json.subject }}", body: "={{ $('Normalize Gmail Message Adapter').item.json.body }}", received_at: "={{ $('Normalize Gmail Message Adapter').item.json.received_at }}", has_attachments: "={{ $('Normalize Gmail Message Adapter').item.json.has_attachments }}", source: "={{ $('Normalize Gmail Message Adapter').item.json.source }}" }, schema: [{ id: 'message_id', displayName: 'message_id', required: true, type: 'string' }, { id: 'sender', displayName: 'sender', required: true, type: 'string' }, { id: 'subject', displayName: 'subject', required: true, type: 'string' }, { id: 'body', displayName: 'body', required: true, type: 'string' }, { id: 'received_at', displayName: 'received_at', required: true, type: 'string' }, { id: 'has_attachments', displayName: 'has_attachments', required: true, type: 'boolean' }, { id: 'source', displayName: 'source', required: true, type: 'string' }] }, options: { waitForSubWorkflow: true } },
  },
});

const format = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Format Gmail Ingestion Outcome', position: [0, 0], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const adapter = $('Normalize Gmail Message Adapter').item.json || {}; const intake = $json || {}; const status = intake.status || intake.result || (intake.error ? 'database_failure' : 'unknown'); return { json: { schema_version: '4C', status, result: status, source: 'gmail', provider: 'gmail', provider_message_id: adapter.provider_message_id || adapter.message_id, normalized_email: { message_id: adapter.message_id, sender: adapter.sender, subject: adapter.subject, body: adapter.body, received_at: adapter.received_at, has_attachments: adapter.has_attachments, source: adapter.source }, attachment_metadata: adapter.attachment_metadata, attachment_contents_downloaded: false, source_mutation: 'none', adapter_contract: adapter.adapter_contract, intake_result: intake } };` }, output: [{ schema_version: '4C', status: 'accepted', result: 'accepted', source: 'gmail', provider: 'gmail', attachment_contents_downloaded: false, source_mutation: 'none' }] },
});

const fanout = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Fan Out Gmail PDF Attachment Handoffs', position: [-520, 220],
    parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: `const output = []; for (const item of $input.all()) { const source = item.json || {}; if (source.label_name !== 'NEXUS_OPS_TEST' || source.label_allowed !== true) continue; for (const [property, binary] of Object.entries(item.binary || {})) { const name = String(binary?.fileName || property); const mime = String(binary?.mimeType || ''); if (mime !== 'application/pdf' && !/\\.pdf$/i.test(name)) continue; const id = String(binary?.id || binary?.attachmentId || property); output.push({ json: { gmail_message_id: source.message_id, gmail_thread_id: source.thread_id, label_name: source.label_name, provider_attachment_id: id, file_name: name.slice(0, 512), claimed_mime_type: mime, correlation_id: 'gmail:' + source.message_id + ':' + id, received_at: source.received_at, max_bytes: '10485760', max_pages: '20' }, binary: { data: binary } }); } } return output;` },
    output: [{ gmail_message_id: 'gmail-message-id', gmail_thread_id: 'gmail-thread-id', label_name: 'NEXUS_OPS_TEST', provider_attachment_id: 'attachment-0', file_name: 'invoice.pdf', claimed_mime_type: 'application/pdf', correlation_id: 'gmail:gmail-message-id:attachment-0', received_at: '2026-11-29T10:30:00.000Z', max_bytes: '10485760', max_pages: '20' }],
  },
});

const runAttachment = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Run Gmail Attachment Intake', position: [-280, 220],
    parameters: { source: 'database', workflowId: { __rl: true, mode: 'id', value: 'FCYxU2nBBba7BxZR' }, mode: 'each', workflowInputs: { mappingMode: 'defineBelow', value: { gmail_message_id: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.gmail_message_id }}", gmail_thread_id: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.gmail_thread_id }}", label_name: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.label_name }}", provider_attachment_id: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.provider_attachment_id }}", file_name: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.file_name }}", claimed_mime_type: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.claimed_mime_type }}", correlation_id: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.correlation_id }}", received_at: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.received_at }}", max_bytes: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.max_bytes }}", max_pages: "={{ $('Fan Out Gmail PDF Attachment Handoffs').item.json.max_pages }}" }, schema: [{ id: 'gmail_message_id', displayName: 'gmail_message_id', required: true, type: 'string' }, { id: 'gmail_thread_id', displayName: 'gmail_thread_id', required: true, type: 'string' }, { id: 'label_name', displayName: 'label_name', required: true, type: 'string' }, { id: 'provider_attachment_id', displayName: 'provider_attachment_id', required: true, type: 'string' }, { id: 'file_name', displayName: 'file_name', required: true, type: 'string' }, { id: 'claimed_mime_type', displayName: 'claimed_mime_type', required: true, type: 'string' }, { id: 'correlation_id', displayName: 'correlation_id', required: true, type: 'string' }, { id: 'received_at', displayName: 'received_at', required: true, type: 'string' }, { id: 'max_bytes', displayName: 'max_bytes', required: true, type: 'string' }, { id: 'max_pages', displayName: 'max_pages', required: true, type: 'string' }] }, options: { waitForSubWorkflow: true } },
    output: [{ schema_version: '4C', result: 'persisted', processing_status: 'completed', no_external_action: true }],
  },
});

const runSelective = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Run Selective Gmail Attachment Retrieval', position: [-520, 420],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: 'BAo8zWQICmtRR0P3' }, mode: 'once',
      workflowInputs: { mappingMode: 'defineBelow', value: {
        gmail_message_id: "={{ $('Normalize Gmail Message Adapter').item.json.message_id }}",
        gmail_thread_id: "={{ $('Normalize Gmail Message Adapter').item.json.thread_id }}",
        label_name: "={{ $('Normalize Gmail Message Adapter').item.json.label_name }}",
        label_id: 'Label_8285720738234938675', mock_mode: false, mock_message: '{}',
        correlation_id: "={{ 'gmail:' + $('Normalize Gmail Message Adapter').item.json.message_id }}",
        received_at: "={{ $('Normalize Gmail Message Adapter').item.json.received_at }}",
        max_bytes: '10485760', max_attachments: '10', pdf_base64: '',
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
      ] },
      options: { waitForSubWorkflow: true },
    },
    output: [{ schema_version: '4D', result: 'selective_retrieval_complete', no_external_action: true }],
  },
});

const summarizeDiscovery = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Decide Gmail Attachment-First Routing', position: [-220, 420],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const adapter = $('Normalize Gmail Message Adapter').item.json || {};
const rows = $('Run Selective Gmail Attachment Retrieval').all().map((item) => item.json || {});
const failed = rows.some((row) => row.retrieval_status === 'failed' || ['retrieval_failed', 'rejected_signature', 'rejected_declared_size'].includes(String(row.result || row.retrieval_action || '')));
const invoicePath = rows.some((row) => row.retrieval_status === 'retrieved' || ['completion_recorded', 'persisted', 'invoice_processed'].includes(String(row.result || '')) || row.processing_status === 'completed');
const routeEmail = !failed && !invoicePath;
return { json: { ...adapter, attachment_discovery_status: failed ? 'discovery_failed' : (invoicePath ? 'confirmed_present' : 'confirmed_none'), attachment_processing_outcome: failed ? 'retryable_attachment_failure' : (invoicePath ? 'invoice_attachment_path' : 'no_eligible_invoice_attachment'), route_email: routeEmail, attachment_rows: rows.map((row) => ({ result: row.result || null, retrieval_status: row.retrieval_status || null, retrieval_action: row.retrieval_action || null, correlation_id: row.correlation_id || null })) } };` },
    output: [{ schema_version: '4E.1', route_email: true, attachment_discovery_status: 'confirmed_none', attachment_processing_outcome: 'no_eligible_invoice_attachment' }],
  },
});

const routeAttachmentOutcome = ifElse({
  version: 2.4,
  config: { name: 'Route Email or Attachment-Only Business Path', position: [20, 420], parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $json.route_email }}'), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } }, output: [{ route_email: true }, { route_email: false }] },
});

const persistAttachmentEmail = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Persist Attachment-First Email Correlation', position: [260, 520],
    parameters: { resource: 'database', operation: 'executeQuery', query: 'SELECT * FROM nexus_ops.persist_valid_email($1::text,$2::text,$3::text,$4::text,$5::text,$6::timestamptz,TRUE);', options: { queryBatching: 'single', queryReplacement: expr('{{ [ $json.source, $json.message_id, $json.sender, $json.subject, $json.body, $json.received_at ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false } },
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') }, onError: 'continueRegularOutput', output: [{ processing_status: 'accepted', incoming_email_id: 1, processing_event_id: 1 }],
  },
});

const formatAttachmentFirstOutcome = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Format Attachment-First Gmail Outcome', position: [520, 520], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const source = $('Decide Gmail Attachment-First Routing').item.json || {}; const result = source.attachment_processing_outcome === 'retryable_attachment_failure' ? 'attachment_discovery_retryable' : 'attachment_business_path_completed'; return { json: { schema_version: '4E.1', status: result, result, provider_message_id: source.provider_message_id || source.message_id, attachment_discovery_status: source.attachment_discovery_status, attachment_processing_outcome: source.attachment_processing_outcome, correlation_id: 'gmail:' + source.message_id, no_external_action: true, audit_preserved: true } };` }, output: [{ schema_version: '4E.1', status: 'attachment_business_path_completed', result: 'attachment_business_path_completed', no_external_action: true }] },
});

const note = node({ type: 'n8n-nodes-base.stickyNote', version: 1, config: { name: 'Phase 4C Gmail Attachment Safety Notes', position: [-980, -360], parameters: { content: '## Phase 4C — Gmail attachment safety gate\n\nThe exact NEXUS_OPS_TEST label ID is required and the workflow remains inactive. downloadAttachments stays false because the native Gmail node cannot retrieve one attachment part without downloading all attachments. The dormant branch preserves only already-present binaries and forwards only PDF-claimed binaries into the reusable guard. No Gmail mutation or external action occurs.', width: 700, height: 300, color: 5 } } });

adapter.to(runSelective);
runSelective.to(summarizeDiscovery).to(routeAttachmentOutcome);
routeAttachmentOutcome.onTrue(runIntake).to(format);
routeAttachmentOutcome.onFalse(persistAttachmentEmail).to(formatAttachmentFirstOutcome);

const graph = workflow('phase-4c-gmail-ingestion', 'NEXUS OPS | Gmail Ingestion')
  .add(gmailTrigger)
  .to(adapter)
  .add(note);

export default graph;
