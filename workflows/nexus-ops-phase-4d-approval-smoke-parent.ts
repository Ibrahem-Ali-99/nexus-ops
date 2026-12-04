import { workflow, node, trigger, newCredential, expr } from '@n8n/workflow-sdk';

const manual = trigger({
  type: 'n8n-nodes-base.manualTrigger', version: 1,
  config: { name: 'Manual Phase 4D Approval Smoke', position: [-520, 0], parameters: {} },
  output: [{}],
});

const callIntegration = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Invoke Invoice Approval Integration', position: [-240, 0],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: 'RliG6pts2IH7Dmjq' }, mode: 'once',
      workflowInputs: { mappingMode: 'defineBelow', value: {
        invoice_id: expr('{{ 67 }}'),
        reconciliation_status: 'matched',
        correlation_id: 'phase-4d-approval-smoke:invoice:67',
        mode: 'create',
        decision_state: '',
      }, schema: [
        { id: 'invoice_id', displayName: 'invoice_id', required: true, type: 'number' },
        { id: 'reconciliation_status', displayName: 'reconciliation_status', required: true, type: 'string' },
        { id: 'correlation_id', displayName: 'correlation_id', required: true, type: 'string' },
        { id: 'mode', displayName: 'mode', required: true, type: 'string' },
        { id: 'decision_state', displayName: 'decision_state', required: true, type: 'string' },
      ] },
      options: { waitForSubWorkflow: true },
    },
    onError: 'stopWorkflow',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ result: 'created', invoice_id: 67, approval_id: 1, notification_id: 1, approval_state: 'pending', no_external_action: true }],
  },
});

const format = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Format Approval Smoke Result', position: [40, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `return { json: { synthetic: true, approval_integration: $json, no_external_action: true } };` },
    output: [{ synthetic: true, approval_integration: { result: 'created', approval_state: 'pending' }, no_external_action: true }],
  },
});

const applyDecision = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Apply Synthetic Approval Decision', position: [40, 0],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: 'RliG6pts2IH7Dmjq' }, mode: 'once',
      workflowInputs: { mappingMode: 'defineBelow', value: {
        invoice_id: expr('{{ 67 }}'), reconciliation_status: 'matched', correlation_id: 'phase-4d-approval-smoke:invoice:67', mode: 'apply', decision_state: 'approved',
      }, schema: [
        { id: 'invoice_id', displayName: 'invoice_id', required: true, type: 'number' },
        { id: 'reconciliation_status', displayName: 'reconciliation_status', required: true, type: 'string' },
        { id: 'correlation_id', displayName: 'correlation_id', required: true, type: 'string' },
        { id: 'mode', displayName: 'mode', required: true, type: 'string' },
        { id: 'decision_state', displayName: 'decision_state', required: true, type: 'string' },
      ] },
      options: { waitForSubWorkflow: true },
    },
    onError: 'stopWorkflow',
    credentials: { postgres: newCredential('NEXUS OPS PostgreSQL') },
    output: [{ result: 'applied', invoice_id: 67, approval_id: 63, decision_state: 'approved', no_external_action: true }],
  },
});

export default workflow('phase-4d-approval-smoke-parent', 'NEXUS OPS | Phase 4D Approval Smoke Parent')
  .add(manual).to(callIntegration).to(applyDecision).to(format);
