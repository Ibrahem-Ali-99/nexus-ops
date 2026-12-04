'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { evaluate } = require('../eval/support_lockout_7b3e_policy.js');

test('access_lockout_v1 is not adopted on targeted 7B.3E lockout set', () => {
  const report = evaluate('eval/datasets/support-lockout-7b3e-val-v1.jsonl');
  assert.equal(report.adoption.access_lockout_v1, false);
  const lock = report.policies.access_lockout_v1;
  assert.ok(lock.cases.find((c) => c.id === 'i7b3e-lockout-021').ok);
  assert.ok(lock.cases.find((c) => c.id === 'i7b3e-lockout-031').ok);
});