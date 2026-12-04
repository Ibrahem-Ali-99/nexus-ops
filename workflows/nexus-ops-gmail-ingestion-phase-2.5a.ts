import { workflow, node, trigger, newCredential } from '@n8n/workflow-sdk';

const gmailTrigger = trigger({
  type: 'n8n-nodes-base.gmailTrigger',
  version: 1.4,
  config: {
    name: 'Gmail Trigger',
    position: [-980, 0],
    parameters: {
      pollTimes: { item: [{ mode: 'everyX', value: 5, unit: 'minutes' }] },
      authentication: 'oAuth2',
      event: 'messageReceived',
      simple: false,
      maxResults: 10,
      filters: {
        q: 'label:NEXUS_OPS_TEST -label:NEXUS_OPS_HANDLED -in:spam -in:trash',
        readStatus: 'both',
        includeSpamTrash: false,
        includeDrafts: false,
      },
      options: { downloadAttachments: false },
    },
    credentials: { gmailOAuth2: newCredential('NEXUS OPS Gmail OAuth2') },
  },
});

const adapter = node({
  type: 'n8n-nodes-base.code',
  version: 2,
  config: {
    name: 'Normalize Gmail Message Adapter',
    position: [-680, 0],
    parameters: {
      mode: 'runOnceForEachItem',
      language: 'javaScript',
      jsCode: `const input = $json || {};
const headers = input.headers && typeof input.headers === 'object' ? input.headers : {};
const header = (name) => {
  const lower = name.toLowerCase();
  const direct = headers[name] ?? headers[lower];
  if (typeof direct === 'string') return direct;
  const found = Object.keys(headers).find((key) => key.toLowerCase() === lower);
  return found ? headers[found] : '';
};
const textValue = (value) => typeof value === 'string' ? value.trim() : '';
const parseAddress = (value) => {
  const source = textValue(value);
  const match = source.match(/<([^<>]+)>/);
  return textValue(match ? match[1] : source).toLowerCase();
};
const decodeEntities = (value) => value.replace(/&nbsp;/gi, ' ').replace(/&amp;/gi, '&').replace(/&lt;/gi, '<').replace(/&gt;/gi, '>').replace(/&quot;/gi, '"').replace(/&#39;/gi, "'");
const htmlToText = (value) => decodeEntities(textValue(value).replace(/<style[\\s\\S]*?<\\/style>/gi, ' ').replace(/<script[\\s\\S]*?<\\/script>/gi, ' ').replace(/<[^>]+>/g, ' ')).replace(/\\s+/g, ' ').trim();
const addAttachment = (value, names) => {
  if (!value || typeof value !== 'object') return;
  if (Array.isArray(value)) { value.forEach((part) => addAttachment(part, names)); return; }
  const filename = textValue(value.filename || value.name);
  const attachmentId = value.body && typeof value.body === 'object' ? textValue(value.body.attachmentId) : '';
  if ((filename || attachmentId) && (filename || attachmentId)) names.push(filename || '[unnamed]');
  if (Array.isArray(value.parts)) value.parts.forEach((part) => addAttachment(part, names));
}

const gmailMessageId = textValue(input.id || input.messageId || header('message-id'));
const threadId = textValue(input.threadId || input.thread_id);
const fromValue = input.from && typeof input.from === 'object' && Array.isArray(input.from.value) ? input.from.value[0] : input.from;
const sender = parseAddress(fromValue && typeof fromValue === 'object' ? (fromValue.address || fromValue.email) : (fromValue || input.From || header('from')));
const subject = textValue(input.subject ?? input.Subject ?? header('subject'));
const plainBody = textValue(input.text || input.textPlain || input.body_text);
const htmlBody = textValue(input.html || input.htmlBody || input.body_html);
const body = plainBody || htmlToText(htmlBody);
const bodyFormat = plainBody ? 'text' : (htmlBody ? 'html_fallback' : 'empty');
const dateValue = input.date || input.received_at || input.internalDate || header('date');
const parsedDate = typeof dateValue === 'number' || /^\\d+$/.test(String(dateValue)) ? new Date(Number(dateValue)) : new Date(dateValue);
const receivedAt = Number.isNaN(parsedDate.getTime()) ? textValue(dateValue) : parsedDate.toISOString();
const attachmentNames = [];
addAttachment(input.attachments, attachmentNames);
addAttachment(input.parts, attachmentNames);
addAttachment(input.payload, attachmentNames);
const uniqueAttachmentNames = [...new Set(attachmentNames)];
const normalized = {
  schema_version: '2.5a',
  source: 'gmail',
  message_id: gmailMessageId,
  sender,
  subject,
  body,
  received_at: receivedAt,
  has_attachments: uniqueAttachmentNames.length > 0,
};
return { json: {
  ...normalized,
  provider: 'gmail',
  provider_message_id: gmailMessageId,
  thread_id: threadId,
  body_format: bodyFormat,
  body_was_html_only: !plainBody && Boolean(htmlBody),
  attachment_metadata: { has_attachments: uniqueAttachmentNames.length > 0, count: uniqueAttachmentNames.length, names: uniqueAttachmentNames },
  attachment_contents_downloaded: false,
  adapter_contract: 'nexus_ops.email.v1',
  source_mutation: 'none',
} };`,
    },
    output: [{ schema_version: '2.5a', source: 'gmail', provider: 'gmail', message_id: 'gmail-message-id', sender: 'sender@example.com', subject: 'subject', body: 'body', received_at: '2026-11-28T10:30:00.000Z', has_attachments: false, attachment_metadata: { has_attachments: false, count: 0, names: [] }, attachment_contents_downloaded: false, source_mutation: 'none' }],
  },
});

const runIntake = node({
  type: 'n8n-nodes-base.executeWorkflow',
  version: 1.4,
  config: {
    name: 'Run Normalized Email Intake',
    position: [-340, 0],
    parameters: {
      source: 'database',
      workflowId: { __rl: true, mode: 'id', value: 'I724WXSqjLtgj8KI' },
      workflowInputs: {
        mappingMode: 'defineBelow',
        value: {
          message_id: "={{ $('Normalize Gmail Message Adapter').item.json.message_id }}",
          sender: "={{ $('Normalize Gmail Message Adapter').item.json.sender }}",
          subject: "={{ $('Normalize Gmail Message Adapter').item.json.subject }}",
          body: "={{ $('Normalize Gmail Message Adapter').item.json.body }}",
          received_at: "={{ $('Normalize Gmail Message Adapter').item.json.received_at }}",
          has_attachments: "={{ $('Normalize Gmail Message Adapter').item.json.has_attachments }}",
          source: "={{ $('Normalize Gmail Message Adapter').item.json.source }}",
        },
        schema: [
          { id: 'message_id', displayName: 'message_id', required: true, type: 'string' },
          { id: 'sender', displayName: 'sender', required: true, type: 'string' },
          { id: 'subject', displayName: 'subject', required: true, type: 'string' },
          { id: 'body', displayName: 'body', required: true, type: 'string' },
          { id: 'received_at', displayName: 'received_at', required: true, type: 'string' },
          { id: 'has_attachments', displayName: 'has_attachments', required: true, type: 'boolean' },
          { id: 'source', displayName: 'source', required: true, type: 'string' },
        ],
      },
      mode: 'once',
      options: { waitForSubWorkflow: true },
      operation: 'call_workflow',
    },
  },
});

const formatOutcome = node({
  type: 'n8n-nodes-base.code',
  version: 2,
  config: {
    name: 'Format Gmail Ingestion Outcome',
    position: [0, 0],
    parameters: {
      mode: 'runOnceForEachItem',
      language: 'javaScript',
      jsCode: `const adapter = $('Normalize Gmail Message Adapter').item.json || {};
const intake = $json || {};
const status = intake.status || intake.result || (intake.error ? 'database_failure' : 'unknown');
return { json: {
  schema_version: '2.5a',
  status,
  result: status,
  source: 'gmail',
  provider: 'gmail',
  provider_message_id: adapter.provider_message_id || adapter.message_id,
  normalized_email: { message_id: adapter.message_id, sender: adapter.sender, subject: adapter.subject, body: adapter.body, received_at: adapter.received_at, has_attachments: adapter.has_attachments, source: adapter.source },
  attachment_metadata: adapter.attachment_metadata,
  attachment_contents_downloaded: false,
  source_mutation: 'none',
  adapter_contract: adapter.adapter_contract,
  intake_result: intake,
} };`,
    },
    output: [{ schema_version: '2.5a', status: 'accepted', result: 'accepted', source: 'gmail', provider: 'gmail', provider_message_id: 'gmail-message-id', attachment_contents_downloaded: false, source_mutation: 'none' }],
  },
});

const note = node({
  type: 'n8n-nodes-base.stickyNote',
  version: 1,
  config: {
    name: 'Phase 2.5A Gmail Safety Notes',
    position: [-980, -360],
    parameters: {
      content: '## Phase 2.5A — Gmail ingestion preparation\n\nThe trigger is intentionally dormant and uses a five-minute poll with the Gmail query `label:NEXUS_OPS_TEST -label:NEXUS_OPS_HANDLED -in:spam -in:trash`. Create and apply `NEXUS_OPS_TEST` manually before any future activation.\n\nOnly read-only message data is mapped. Attachment contents are not downloaded. This workflow never sends, deletes, archives, marks read, or applies labels. Atomic source/message idempotency remains in the existing intake database function.',
      width: 620,
      height: 300,
      color: 5,
    },
  },
});

export default workflow('phase-2-5a-gmail-ingestion', 'NEXUS OPS | Gmail Ingestion')
  .add(gmailTrigger)
  .to(adapter)
  .to(runIntake)
  .to(formatOutcome)
  .add(note)
  .group('Provider Adapter', [adapter, runIntake, formatOutcome], { description: 'Maps parsed Gmail messages into the provider-independent email contract and calls the existing intake pipeline.' });
