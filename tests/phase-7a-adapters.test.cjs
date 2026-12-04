'use strict';
const assert = require('node:assert/strict');
const test = require('node:test');
const { nexusOpsTelegramPolling } = require('../custom-nodes/nexusOpsTelegramPolling.node.js');
const { nexusOpsDocumentGuard } = require('../custom-nodes/nexusOpsDocumentGuard.node.js');
const { nexusOpsTesseract } = require('../custom-nodes/nexusOpsTesseract.node.js');

function telegram(baseUrl, token, transport) {
  return nexusOpsTelegramPolling.prototype.execute.call({
    getNodeParameter: () => 'getMe',
    getCredentials: async () => ({ baseUrl, accessToken: token }),
    helpers: { request: transport },
  });
}

test('Telegram polling accepts only its canonical credential endpoint and does not follow redirects', async () => {
  const token = '1234567:release-test';
  const noNetwork = async () => assert.fail('Unexpected provider request');
  await assert.rejects(telegram('http://api.telegram.org', token, noNetwork), /base URL/);
  await assert.rejects(telegram('https://api.telegram.org:8443', token, noNetwork), /base URL/);
  await assert.rejects(telegram('https://api.telegram.org/other', token, noNetwork), /base URL/);
  await assert.rejects(telegram(undefined, 'test format', noNetwork), /invalid format/);
  const valid = await telegram('https://api.telegram.org/', token, async options => {
    assert.equal(options.uri, 'https://api.telegram.org/bot' + token + '/getMe');
    assert.equal(options.followRedirect, false);
    assert.equal(options.followAllRedirects, false);
    return { ok: true, result: { fixture: true } };
  });
  assert.deepEqual(valid, [[{ json: { ok: true, result: { fixture: true } } }]]);
  const failed = await telegram(undefined, token, async () => { throw new Error('private transport diagnostic'); });
  assert.deepEqual(failed, [[{ json: { ok: false, error_code: 599, error_type: 'transport_failure' } }]]);
});

test('Document nodes reject invalid inputs through their normal validation path', async () => {
  const context = {
    getNodeParameter: (_key, _index) => undefined,
    getInputData: () => [{ json: { source: 'release-audit' }, binary: { data: { fileName: 'fixture.pdf' } } }],
    helpers: { getBinaryDataBuffer: async () => Buffer.from('a plain-text fixture') },
  };
  const guard = await nexusOpsDocumentGuard.prototype.execute.call(context);
  assert.equal(guard[0][0].json.document_guard.error_code, 'PDF_HEADER_INVALID');
  const ocr = await nexusOpsTesseract.prototype.execute.call(context);
  assert.equal(ocr[0][0].json.ocr.error_code, 'OCR_INVALID_PDF');
});
