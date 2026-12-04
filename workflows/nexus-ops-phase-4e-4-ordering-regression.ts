import { workflow, node, trigger, expr, ifElse } from '@n8n/workflow-sdk';

const manual = trigger({
  type: 'n8n-nodes-base.manualTrigger', version: 1,
  config: { name: 'Manual Phase 4E.4 Ordering Regression', position: [-980, 0], parameters: {} },
  output: [{}],
});

const rejectedCase = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Build Unsuccessful Recovery Case', position: [-760, 0],
    parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `return { json: { case_id: 'rejected', correction_must_not_run: true, no_external_action: true } };` },
    output: [{ case_id: 'rejected', correction_must_not_run: true, no_external_action: true }],
  },
});

const child = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Invoke Unsuccessful Recovery Fixture', position: [-500, 0],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: '1cTptk5aRrURPRmr' }, mode: 'once',
      workflowInputs: { mappingMode: 'defineBelow', value: { case_id: expr('{{ $json.case_id }}') }, schema: [{ id: 'case_id', displayName: 'case_id', required: true, type: 'string' }] },
      options: { waitForSubWorkflow: true },
    },
    onError: 'stopWorkflow',
    output: [{ case_id: 'rejected', result: 'rejected', event_envelope: { durability_status: 'recorded' } }],
  },
});

const gate = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Evaluate Durable Recovery Gate', position: [-240, 0],
    parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: `const results = $input.all().map((item) => item.json || {}); const blocked = results.some((value) => ['failed', 'rejected', 'review'].includes(String(value.result || '')) || value.event_envelope?.durability_status === 'failed'); return [{ json: { correction_allowed: !blocked, blocked_by_unsuccessful_processing: blocked, no_external_action: true }, pairedItem: $input.all().map((_, index) => ({ item: index })) }];` },
    output: [{ correction_allowed: false, blocked_by_unsuccessful_processing: true, no_external_action: true }],
  },
});

const decision = ifElse({
  version: 2.4,
  config: { name: 'Block Correction Until Durable', position: [0, 0], parameters: { conditions: { options: { caseSensitive: true, leftValue: '', typeValidation: 'strict', version: 2 }, conditions: [{ leftValue: expr('{{ $json.correction_allowed }}'), rightValue: true, operator: { type: 'boolean', operation: 'true', name: 'filter.operator.true' } }], combinator: 'and' } }, output: [{ correction_allowed: true }, { correction_allowed: false }] },
});

const pass = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Record Ordering Regression Pass', position: [260, 120], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `return { json: { test: 'failed-recovery-does-not-supersede', passed: true, correction_invoked: false, no_external_action: true } };` }, output: [{ test: 'failed-recovery-does-not-supersede', passed: true, correction_invoked: false, no_external_action: true }] },
});

const unexpected = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: { name: 'Unexpected Correction Reach', position: [260, -120], parameters: { mode: 'runOnceForEachItem', language: 'javaScript', jsCode: `throw new Error('CORRECTION_REACHED_BEFORE_DURABLE_RECOVERY');` }, output: [{ passed: false }] },
});

export default workflow('phase-4e-4-ordering-regression', 'NEXUS OPS | Phase 4E.4 Recovery Ordering Regression')
  .add(manual)
  .to(rejectedCase)
  .to(child)
  .to(gate)
  .to(decision.onTrue(unexpected).onFalse(pass));
