'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

function choosePriority(urgency, impact, category, fullEvidence = '') {
  const u = String(urgency || '');
  const i = String(impact || '');
  const blob = `${u} ${i} ${fullEvidence}`.toLowerCase();
  const impactL = i.toLowerCase();
  if (category === 'access' && /(unable to sign in|cannot log in|locked out|sign in to)/.test(blob) && /(blocked|cannot work|team is blocked|my team)/.test(blob)) return 'high';
  if (category === 'access' && /(unable to sign in|locked out)/.test(blob)) return 'high';
  return 'normal';
}

function persistPriority(evidence, urgency, impact, category) {
  if (/(not a production outage|not affecting all users|no production outage|not completely down)/.test(evidence)) return 'normal';
  return choosePriority(urgency, impact, category, evidence);
}

test('access lockout maps to high priority', () => {
  const evidence = 'sam okonkwo. i am unable to sign in to the dashboard. my team is blocked.';
  assert.equal(persistPriority(evidence, 'Unable to sign in', 'My team is blocked', 'access'), 'high');
});

test('negated outage stays normal', () => {
  const evidence = 'this is not a production outage and not affecting all users. customer portal is slow for me only.';
  assert.equal(persistPriority(evidence, 'slow for me only', '', 'availability'), 'normal');
});