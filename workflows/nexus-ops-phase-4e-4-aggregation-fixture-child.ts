import { workflow, node, trigger } from '@n8n/workflow-sdk';

const receive = trigger({
  type: 'n8n-nodes-base.executeWorkflowTrigger', version: 1.3,
  config: {
    name: 'Receive Aggregation Fixture Case', position: [-520, 0], parameters: {
      inputSource: 'workflowInputs',
      workflowInputs: { values: [{ name: 'case_id', type: 'string' }] },
    },
  },
  output: [{ case_id: 'single' }],
});

const emit = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Emit Native MIME Result Shape', position: [-240, 0],
    parameters: {
      mode: 'runOnceForAllItems', language: 'javaScript',
      jsCode: `const caseId = String($input.first()?.json?.case_id || '');
const envelope = (outcome, index) => ({ case_id: caseId, result: outcome, invoice_id: outcome === 'created' ? 900 + index : undefined, event_envelope: { gmail_message_id: 'fixture:' + caseId, correlation_id: 'fixture:' + caseId + ':' + index, processing_outcome: outcome, durability_status: outcome === 'rejected' ? 'recorded' : 'recorded' } });
if (caseId === 'empty') return [{ json: { case_id: caseId, empty_sentinel: true, result: 'empty', event_envelope: { correlation_id: 'fixture:empty', durability_status: 'recorded' } } }];
if (caseId === 'single') return [{ json: envelope('created', 1) }];
if (caseId === 'multi') return [{ json: envelope('created', 1) }, { json: envelope('created', 2) }];
if (caseId === 'rejected') return [{ json: { ...envelope('rejected', 1), invoice_id: undefined } }];
if (caseId === 'mixed') return [{ json: envelope('created', 1) }, { json: { ...envelope('skipped_unrelated', 2), invoice_id: undefined } }];
throw new Error('UNKNOWN_FIXTURE_CASE');`,
    },
    output: [{ case_id: 'single', result: 'created', invoice_id: 901, event_envelope: { durability_status: 'recorded' } }],
  },
});

export default workflow('phase-4e-4-aggregation-fixture-child', 'NEXUS OPS | Phase 4E.4 Recovery Aggregation Fixture Child')
  .add(receive)
  .to(emit);
