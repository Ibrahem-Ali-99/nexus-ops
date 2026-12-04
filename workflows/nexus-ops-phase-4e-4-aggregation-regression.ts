import { workflow, node, trigger, expr } from '@n8n/workflow-sdk';

const manual = trigger({
  type: 'n8n-nodes-base.manualTrigger', version: 1,
  config: { name: 'Manual Phase 4E.4 Aggregation Regression', position: [-980, 0], parameters: {} },
  output: [{}],
});

const cases = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Build Native Aggregation Cases', position: [-760, 0],
    parameters: { mode: 'runOnceForAllItems', language: 'javaScript', jsCode: `return ['empty', 'single', 'multi', 'rejected', 'mixed'].map((case_id) => ({ json: { case_id } }));` },
    output: [{ case_id: 'empty' }, { case_id: 'single' }, { case_id: 'multi' }, { case_id: 'rejected' }, { case_id: 'mixed' }],
  },
});

const child = node({
  type: 'n8n-nodes-base.executeWorkflow', version: 1.4,
  config: {
    name: 'Invoke Native Aggregation Fixture Child', position: [-480, 0],
    parameters: {
      source: 'database', workflowId: { __rl: true, mode: 'id', value: '1cTptk5aRrURPRmr' }, mode: 'each',
      workflowInputs: { mappingMode: 'defineBelow', value: { case_id: expr('{{ $json.case_id }}') }, schema: [{ id: 'case_id', displayName: 'case_id', required: true, type: 'string' }] },
      options: { waitForSubWorkflow: true },
    },
    onError: 'stopWorkflow',
    output: [{ case_id: 'single', result: 'created', invoice_id: 901, event_envelope: { durability_status: 'recorded' } }],
  },
});

const aggregate = node({
  type: 'n8n-nodes-base.code', version: 2,
  config: {
    name: 'Aggregate Stable Recovery Envelopes', position: [-180, 0],
    parameters: {
      mode: 'runOnceForAllItems', language: 'javaScript',
      jsCode: `const expected = { empty: { count: 0, statuses: [] }, single: { count: 1, statuses: ['created'] }, multi: { count: 2, statuses: ['created', 'created'] }, rejected: { count: 1, statuses: ['rejected'] }, mixed: { count: 2, statuses: ['created', 'skipped_unrelated'] } };
const groups = new Map(Object.keys(expected).map((key) => [key, []]));
for (const item of $input.all()) { const value = item.json || {}; if (groups.has(value.case_id) && !value.empty_sentinel) groups.get(value.case_id).push(value); }
const report = Object.entries(expected).map(([caseId, rule]) => { const values = groups.get(caseId) || []; const statuses = values.map((value) => String(value.result || '')).sort(); const expectedStatuses = [...rule.statuses].sort(); const passed = values.length === rule.count && JSON.stringify(statuses) === JSON.stringify(expectedStatuses) && values.every((value) => value.event_envelope && value.event_envelope.correlation_id && value.event_envelope.durability_status === 'recorded'); return { case_id: caseId, observed_count: values.length, observed_statuses: statuses, passed }; });
if (report.some((value) => !value.passed)) throw new Error('RECOVERY_AGGREGATION_REGRESSION_FAILED');
return [{ json: { test_suite: 'phase-4e-4-recovery-aggregation', cases: report, all_passed: true, no_external_action: true }, pairedItem: $input.all().map((_, index) => ({ item: index })) }];`,
    },
    output: [{ test_suite: 'phase-4e-4-recovery-aggregation', all_passed: true, cases: [{ case_id: 'empty', passed: true }, { case_id: 'single', passed: true }, { case_id: 'multi', passed: true }, { case_id: 'rejected', passed: true }, { case_id: 'mixed', passed: true }], no_external_action: true }],
  },
});

export default workflow('phase-4e-4-aggregation-regression', 'NEXUS OPS | Phase 4E.4 Recovery Aggregation Regression')
  .add(manual)
  .to(cases)
  .to(child)
  .to(aggregate)
  .group('Native Recovery Envelope Tests', [cases, child, aggregate], { description: 'Manual-only native parent-to-subworkflow regression for empty, single, multi, rejected and mixed MIME result batches with stable correlation envelopes.' });
