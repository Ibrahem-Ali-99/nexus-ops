import { workflow, node, trigger, newCredential, expr } from '@n8n/workflow-sdk';

const schedule = trigger({
  type: 'n8n-nodes-base.scheduleTrigger',
  version: 1.4,
  config: {
    name: 'Dispatch Every 30 Seconds',
    position: [-900, 0],
    parameters: { rule: { interval: [{ field: 'seconds', secondsInterval: 30 }] }, misfirePolicy: 'skip' },
  },
});

const claim = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Claim Notification Outbox Row',
    position: [-620, 0],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.claim_notification_outbox(120);',
      options: { queryBatching: 'single', replaceEmptyStrings: false },
    },
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ notification_id: 1, event_id: 'event-1', notification_type: 'approval_request', recipient_chat_id: 1001, approval_id: 1, payload: { summary: 'Redacted approval summary', severity: 'normal', token_hash: 'opaque-token-123456' }, attempt_count: 1 }],
  },
});

const send = node({
  type: 'n8n-nodes-base.telegram',
  version: 1.2,
  config: {
    name: 'Send Minimal Telegram Notification',
    position: [-300, 0],
    parameters: {
      resource: 'message',
      operation: 'sendMessage',
      chatId: expr('{{ String($json.recipient_chat_id) }}'),
      text: expr('{{ "<b>NEXUS OPS</b>\\n" + String($json.notification_type || "business notification") + "\\nRecord: " + String(($json.payload && $json.payload.business_record && $json.payload.business_record.entity_type) || "business") + "#" + String(($json.payload && $json.payload.business_record && $json.payload.business_record.entity_id) || "n/a") + "\\nCategory: " + String(($json.payload && $json.payload.category) || "other") + "\\nPriority: " + String(($json.payload && $json.payload.priority) || "normal") + "\\n" + String(($json.payload && $json.payload.summary) || "Action requires review") + "\\nRequired action: " + String(($json.payload && $json.payload.required_action) || "Review the internal record") + (($json.payload && $json.payload.resolved_status) ? "\\nStatus: " + String($json.payload.resolved_status) : "") }}'),
      replyMarkup: expr('{{ $json.approval_id && $json.payload && $json.payload.callback_token ? "inlineKeyboard" : "none" }}'),
      inlineKeyboard: {
        rows: [{ row: { buttons: [
          { text: 'Approve', additionalFields: { callback_data: expr('{{ "n:" + String($json.approval_id) + ":" + String($json.payload.callback_token) + ":approve" }}') } },
          { text: 'Reject', additionalFields: { callback_data: expr('{{ "n:" + String($json.approval_id) + ":" + String($json.payload.callback_token) + ":reject" }}') } },
          { text: 'Review', additionalFields: { callback_data: expr('{{ "n:" + String($json.approval_id) + ":" + String($json.payload.callback_token) + ":review" }}') } },
        ] } }],
      },
      additionalFields: { appendAttribution: false, disable_web_page_preview: true, parse_mode: 'HTML' },
    },
    retryOnFail: true,
    maxTries: 3,
    waitBetweenTries: 5000,
    credentials: { telegramApi: newCredential('NEXUS OPS Telegram Bot') },
    output: [{ ok: true, result: { message_id: 1 } }],
  },
});

const recordDelivery = node({
  type: 'n8n-nodes-base.postgres',
  version: 2.8,
  config: {
    name: 'Record Telegram Delivery',
    position: [20, 0],
    parameters: {
      resource: 'database',
      operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.record_notification_delivery($1::bigint, $2::text);',
      options: {
        queryBatching: 'single',
        queryReplacement: expr('{{ [ $("Claim Notification Outbox Row").item.json.notification_id, $("Send Minimal Telegram Notification").item.json.result.message_id ] }}'),
        treatQueryParametersInSingleQuotesAsText: false,
        replaceEmptyStrings: false,
      },
    },
    onError: 'continueRegularOutput',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ record_notification_delivery: true }],
  },
});

export default workflow('phase-3b-telegram-notification-dispatch', 'NEXUS OPS | Telegram Notification Dispatch')
  .add(schedule)
  .to(claim)
  .to(send)
  .to(recordDelivery)
  .group('Transactional Notification Delivery', [claim, send, recordDelivery], { description: 'Claims one durable outbox row, sends a minimal redacted Telegram message with optional approval buttons, and records the provider message ID.' });
