import { workflow, node, trigger, sticky, newCredential, expr } from '@n8n/workflow-sdk';

const receive = trigger({
  type: 'n8n-nodes-base.executeWorkflowTrigger', version: 1.3,
  config: {
    name: 'Receive Invoice For Reconciliation', position: [-900, 0],
    parameters: {
      inputSource: 'workflowInputs',
      workflowInputs: { values: [
        { name: 'invoice_id', type: 'string' },
        { name: 'correlation_id', type: 'string' },
        { name: 'tolerance_json', type: 'string' },
      ] },
    },
    output: [{ invoice_id: '1', correlation_id: 'phase-4b-native', tolerance_json: '{}' }],
  },
});

const manualFixture = trigger({
  type: 'n8n-nodes-base.manualTrigger', version: 1,
  config: { name: 'Manual Reconciliation Fixture', position: [-900, 260], parameters: {}, output: [{}] },
});

const normalize = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Normalize Reconciliation Input', position: [-620, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const input = $json || {};
const rawId = input.invoice_id ?? 1;
const invoiceId = Number(rawId);
if (!Number.isSafeInteger(invoiceId) || invoiceId <= 0) throw new Error('INVOICE_ID_INVALID');
let tolerance = {};
if (typeof input.tolerance_json === 'string' && input.tolerance_json.trim()) { try { tolerance = JSON.parse(input.tolerance_json); } catch { throw new Error('TOLERANCE_JSON_INVALID'); } }
if (input.tolerance && typeof input.tolerance === 'object') tolerance = input.tolerance;
return { json: { invoice_id: invoiceId, correlation_id: String(input.correlation_id || 'phase-4b-native'), tolerance, no_external_action: true } };` },
    output: [{ invoice_id: 1, correlation_id: 'phase-4b-native', tolerance: {}, no_external_action: true }],
  },
});

const reconcile = node({
  type: 'n8n-nodes-base.postgres', version: 2.8,
  config: {
    name: 'Reconcile Invoice Deterministically', position: [-300, 0],
    parameters: {
      resource: 'database', operation: 'executeQuery',
      query: 'SELECT * FROM nexus_ops.reconcile_invoice($1::bigint, $2::jsonb);',
      options: { queryBatching: 'single', queryReplacement: expr('{{ [ $("Normalize Reconciliation Input").item.json.invoice_id, JSON.stringify($("Normalize Reconciliation Input").item.json.tolerance || {}) ] }}'), treatQueryParametersInSingleQuotesAsText: false, replaceEmptyStrings: false },
    },
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    onError: 'continueRegularOutput',
    output: [{ reconciliation_id: 1, invoice_id: 1, po_id: 1, status: 'matched', duplicate: false, discrepancy_details: [], latency_ms: 3 }],
  },
});

const format = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Format Reconciliation Outcome', position: [20, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `const input = $('Normalize Reconciliation Input').item.json || {};
const result = $json || {};
const failed = Boolean(result.error) || !result.status;
return { json: { schema_version: '4B', correlation_id: input.correlation_id, invoice_id: input.invoice_id, reconciliation_id: failed ? null : (result.reconciliation_id || null), po_id: failed ? null : (result.po_id || null), status: failed ? 'failed' : result.status, duplicate: result.duplicate === true, discrepancy_details: Array.isArray(result.discrepancy_details) ? result.discrepancy_details : [], latency_ms: Number(result.latency_ms || 0), no_external_action: true, error_code: failed ? 'RECONCILIATION_DATABASE_FAILURE' : null } };` },
    output: [{ schema_version: '4B', correlation_id: 'phase-4b-native', invoice_id: 1, reconciliation_id: 1, status: 'matched', duplicate: false, discrepancy_details: [], latency_ms: 3, no_external_action: true }],
  },
});

const note = node({
  type: 'n8n-nodes-base.stickyNote', version: 1,
  config: { name: 'Phase 4B Reconciliation Notes', position: [-880, -320], parameters: { content: '## Phase 4B — Invoice Reconciliation\n\nThe reusable Execute Workflow Trigger accepts an invoice ID and optional JSON tolerances. PostgreSQL NUMERIC and the reconciliation function are authoritative for supplier, PO, receipt, quantity, price, currency, tax, total, duplicate, and partial-match decisions. The manual trigger is synthetic-only for native tests. No LLM, payment, approval, notification, Gmail, Telegram, or external action is used.', width: 720, height: 270, color: 5 } },
});

const graph = workflow('phase-4b-invoice-reconciliation', 'NEXUS OPS | Invoice Reconciliation')
  .add(receive)
  .to(normalize)
  .to(reconcile)
  .to(format)
  .add(manualFixture)
  .to(normalize)
  .add(note)
  .group('Reconcile invoice', [normalize, reconcile, format], { description: 'Matches one invoice against its purchase order and posted goods receipts with durable outcomes.' });

export default graph;
