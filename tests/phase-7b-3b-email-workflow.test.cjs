'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');

function readJson(relativePath) {
  return JSON.parse(fs.readFileSync(path.join(root, relativePath), 'utf8'));
}

function code(workflow, name) {
  const node = workflow.nodes.find((item) => item.name === name);
  assert.ok(node, name);
  return node.parameters.jsCode;
}

test('adopted classifier keeps the contract and the selected review gates', () => {
  const workflow = readJson('workflows/nexus-ops-email-classification-phase-2.3b.json');
  const prepare = code(workflow, 'Prepare Classification Request');
  const validate = code(workflow, 'Validate Classification Response');
  const review = code(workflow, 'Format Classification Review Outcome');
  assert.equal(workflow.active, false);
  assert.equal(workflow.activeVersionId, null);
  assert.equal(workflow.id, 'd985mCyNw8uhthna');
  assert.match(prepare, /const promptVersion = 'phase-7b-3b-boundaries-v1'/);
  assert.match(prepare, /sha256:500a1f067a9f782620b40bee6f7b0c89e17ae61f686b92c24933e4ca4b2b8b41/);
  assert.match(prepare, /additionalProperties: false/);
  assert.match(prepare, /inspectUntrustedText/);
  assert.match(prepare, /promptInjectionDetected = legacyInjection \|\| strong\.detected/);
  assert.match(validate, /UNTRUSTED_INSTRUCTION_REVIEW/);
  assert.match(validate, /UNSUPPORTED_CATEGORY_EVIDENCE/);
  assert.match(validate, /MIXED_EVIDENCE/);
  assert.match(validate, /model_reported_confidence < 0\.55/);
  assert.match(validate, /classification_status: 'valid'/);
  assert.match(review, /authorizes_action: false/);
  assert.doesNotMatch(prepare, /input\.prompt_version \|\| 'phase-2\.3b-v1'/);
});

test('rollback classifier remains the previous production prompt', () => {
  const workflow = readJson('workflows/backups/phase-7b-3b/email-classification-phase-2.3b-v1.json');
  const prepare = code(workflow, 'Prepare Classification Request');
  const validate = code(workflow, 'Validate Classification Response');
  assert.match(prepare, /phase-2\.3b-v1/);
  assert.doesNotMatch(prepare, /phase-7b-3b-boundaries-v1/);
  assert.doesNotMatch(validate, /UNTRUSTED_INSTRUCTION_REVIEW/);
});

test('current intake records the adopted prompt version and historical intake does not', () => {
  const current = readJson('workflows/nexus-ops-email-intake-phase-5d-1.export.json');
  const historical = readJson('workflows/nexus-ops-email-intake-phase-2.3b.json');
  const currentText = JSON.stringify(current);
  const historicalText = JSON.stringify(historical);
  assert.match(currentText, /phase-7b-3b-boundaries-v1/);
  assert.doesNotMatch(currentText, /phase-2\.3b-v1/);
  assert.match(historicalText, /phase-2\.3b-v1/);
  assert.equal(current.active, true);
});

test('sales injection inspector remains in the sales export', () => {
  const sales = fs.readFileSync(path.join(root, 'workflows/nexus-ops-sales-lead-processing-phase-5a.export.json'), 'utf8');
  assert.match(sales, /function inspectUntrustedText/);
  assert.match(sales, /prompt_injection_detected/);
});
