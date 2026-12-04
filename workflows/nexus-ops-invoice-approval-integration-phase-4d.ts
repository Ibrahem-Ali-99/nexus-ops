import { workflow, node, trigger, ifElse, newCredential, expr } from '@n8n/workflow-sdk';

const receive = trigger({
  type: 'n8n-nodes-base.executeWorkflowTrigger', version: 1.3,
  config: {
    name: 'Receive Invoice Approval Integration Request', position: [-900, 0],
    parameters: { inputSource: 'workflowInputs', workflowInputs: { values: [
      { name: 'invoice_id', type: 'number' },
      { name: 'reconciliation_status', type: 'string' },
      { name: 'correlation_id', type: 'string' },
      { name: 'mode', type: 'string' },
      { name: 'decision_state', type: 'string' },
    ] } },
    output: [{ invoice_id: 1, reconciliation_status: 'matched', correlation_id: 'invoice:1', mode: 'create', decision_state: '' }],
  },
});

const route = ifElse({
  version: 2.4,
  config: { name: 'Route Create or Synthetic Decision', position: [-620, 0], parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $json.mode }}'), rightValue: 'apply', operator: { type: 'string', operation: 'equals', name: 'filter.operator.equals' } }], combinator: 'and' } }, output: [{ mode: 'apply' }, { mode: 'create' }] },
});

const create = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: { name: 'Create Invoice Approval and Outbox', position: [-320, 120], parameters: { resource: 'database', operation: 'executeQuery', query: 'SELECT * FROM nexus_ops.create_invoice_approval_and_notification($1::bigint,$2::text,$3::text);', options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Receive Invoice Approval Integration Request").item.json.invoice_id, $("Receive Invoice Approval Integration Request").item.json.reconciliation_status, $("Receive Invoice Approval Integration Request").item.json.correlation_id ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false } }, credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') }, output: [{ invoice_id: 1, approval_id: 1, notification_id: 1, result: 'created', approval_state: 'pending' }] },
});

const apply = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: { name: 'Apply Synthetic Invoice Decision', position: [-320, -120], parameters: { resource: 'database', operation: 'executeQuery', query: "SELECT nexus_ops.apply_invoice_approval_decision_by_invoice($1::bigint,$2::text) AS result;", options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Receive Invoice Approval Integration Request").item.json.invoice_id, $("Receive Invoice Approval Integration Request").item.json.decision_state ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false } }, credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') }, output: [{ result: 'applied' }] },
});

const format = node({ type: 'n8n-nodes-base.code', version: 2, config: { name: 'Format Invoice Approval Integration Outcome', position: [40, 0], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const input = $('Receive Invoice Approval Integration Request').item.json || {}; const db = $json || {}; return { json: { schema_version: '4D', invoice_id: Number(input.invoice_id), mode: input.mode, result: db.result || db.approval_state || 'completed', approval_id: db.approval_id || null, notification_id: db.notification_id || null, no_external_action: true } };` }, output: [{ schema_version: '4D', invoice_id: 1, result: 'created', approval_id: 1, no_external_action: true }] } });

export default workflow('phase-4d-invoice-approval-integration', 'NEXUS OPS | Invoice Approval Integration')
  .add(receive).to(route.onTrue(apply.to(format)).onFalse(create.to(format)))
  .group('Invoice Approval and Outbox', [route, create, apply, format], { description: 'Creates idempotent invoice approval requests and outbox notifications or applies a synthetic regression decision atomically.' });
