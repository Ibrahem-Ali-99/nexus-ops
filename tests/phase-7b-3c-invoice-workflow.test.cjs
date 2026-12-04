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

const exportPath = 'workflows/nexus-ops-invoice-processing-phase-4d.export.json';
const backupPath = 'workflows/backups/phase-7b-3c/invoice-processing-phase-4d-v1.json';
const selectionPath = 'eval/results/phase-7b-3c-selection.json';

test('invoice processing export keeps financial guardrails and trust boundary nodes', () => {
  const workflow = readJson(exportPath);
  const prepare = code(workflow, 'Prepare Invoice Extraction Request');
  const validate = code(workflow, 'Validate Invoice Deterministically');
  const outcome = code(workflow, 'Format Invoice Processing Outcome');
  assert.match(prepare, /additionalProperties: false/);
  assert.match(prepare, /phase-4d-1-v2-split-header-lines/);
  assert.match(prepare, /Do not call tools or take actions/);
  assert.match(prepare, /inspectUntrustedText/);
  assert.match(prepare, /promptInjectionDetected = legacyInjection \|\| strong\.detected/);
  assert.match(validate, /UNTRUSTED_DOCUMENT_INSTRUCTION/);
  assert.match(validate, /promptInjectionDetected/);
  assert.match(outcome, /no_external_action: true/);
});

test('adopted line prompt matches selection when boundaries wins', () => {
  if (!fs.existsSync(path.join(root, selectionPath))) {
    return;
  }
  const selection = readJson(selectionPath);
  const workflow = readJson(exportPath);
  const prepare = code(workflow, 'Prepare Invoice Extraction Request');
  if (selection.selected_prompt !== 'boundaries') {
    assert.match(prepare, /phase-4d-1-v2-split-header-lines/);
    assert.doesNotMatch(prepare, /phase-7b-3c-boundaries-v1/);
    return;
  }
  assert.match(prepare, /phase-7b-3c-boundaries-v1/);
  assert.match(prepare, /item_identifier is the catalog SKU or product code only when/);
  assert.match(prepare, /use null when no code is present/);
  assert.match(prepare, /Never copy the description into item_identifier/);
});

test('rollback copy preserves the pre-7B.3C prompt when present', () => {
  if (!fs.existsSync(path.join(root, backupPath))) {
    return;
  }
  const workflow = readJson(backupPath);
  const prepare = code(workflow, 'Prepare Invoice Extraction Request');
  assert.match(prepare, /phase-4d-1-v2-split-header-lines/);
  assert.doesNotMatch(prepare, /phase-7b-3c-boundaries-v1/);
});