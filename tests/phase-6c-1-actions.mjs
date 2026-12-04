import assert from 'node:assert/strict';
import { readFile, writeFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';

const root = new URL('../', import.meta.url);
const origin = 'http://127.0.0.1:5690';
const ids = JSON.parse(await readFile(process.argv[2], 'utf8'));
const note = 'Scoped synthetic operator verification';
let cookie = '';

async function request(path, { body, method, csrf, urlOrigin = origin } = {}) {
  const response = await fetch(origin + '/api/' + path, {
    method: method || (body === undefined ? 'GET' : 'POST'),
    headers: { Origin: urlOrigin, Cookie: cookie, 'Content-Type': 'application/json', ...(csrf ? { 'X-Nexus-CSRF': csrf } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (response.ok && response.headers.has('set-cookie')) cookie = response.headers.get('set-cookie').split(';')[0];
  return { status: response.status, data: response.status === 204 ? {} : await response.json() };
}

async function login(file) {
  const password = (await readFile(new URL(file, root), 'utf8')).trim();
  assert.equal((await request('session', { body: { password } })).status, 204);
}

const path = (resource, id) => 'actions/' + resource + '/' + id;
const payload = (action, version = '0'.repeat(32)) => ({ action, version, request_key: randomUUID(), note, confirmed: true });
const get = async (resource, id) => (await request(path(resource, id))).data;
const send = (resource, id, body, csrf, urlOrigin) => request(path(resource, id), { body, csrf, urlOrigin });
const logged = [];
async function act(resource, id, action, expected = 'completed') {
  const { version, csrf, actions } = await get(resource, id);
  assert(actions.includes(action), 'Unavailable fixture action: ' + resource + '/' + action);
  const result = await send(resource, id, payload(action, version), csrf);
  assert.equal(result.data.outcome, expected, JSON.stringify(result));
  logged.push(result.data.event_id);
  return result.data.event_id;
}

assert.equal((await request(path('ticket', ids.ticket))).status, 401);
await login('.dashboard-local/operator-password.txt');
assert.equal((await request('session')).data.access, 'read_only');
assert.deepEqual((await get('ticket', ids.ticket)).actions, []);
assert.equal((await send('ticket', ids.ticket, payload('start'))).status, 403);
const oldCookie = cookie;
await new Promise(resolve => setTimeout(resolve, 2100));
await login('.dashboard-local/action-operator-password.txt');
assert.equal((await request('session')).data.access, 'scoped_actions');
const operatorCookie = cookie;
cookie = oldCookie;
assert.equal((await request('session')).status, 401);
cookie = operatorCookie;

const approve = await get('approval', ids.approve);
const proposal = payload('approve', approve.version);
assert.equal((await send('approval', ids.approve, proposal)).status, 403);
assert.equal((await send('approval', ids.approve, proposal, approve.csrf, 'http://example.invalid')).status, 403);
assert.equal((await send('approval', ids.approve, { ...proposal, confirmed: false }, approve.csrf)).status, 422);
const accepted = await send('approval', ids.approve, proposal, approve.csrf);
assert.equal(accepted.data.outcome, 'completed', JSON.stringify(accepted));
logged.push(accepted.data.event_id);
const replay = await send('approval', ids.approve, proposal, approve.csrf);
assert.equal(replay.data.event_id, accepted.data.event_id);
assert.equal(replay.data.replayed, true);
assert.equal((await send('approval', ids.approve, { ...proposal, action: 'reject' }, approve.csrf)).data.outcome, 'idempotency_conflict');
assert.equal((await send('approval', ids.approve, payload('reject', approve.version), approve.csrf)).data.outcome, 'terminal');

await act('approval', ids.reject, 'reject');
await act('approval', ids.review, 'review');
for (const name of ['expired', 'unauthorized']) {
  const caps = await get('approval', ids[name]);
  assert.deepEqual(caps.actions, []);
  assert.equal((await send('approval', ids[name], payload('approve', caps.version), caps.csrf)).data.outcome, name);
}
await act('human_review', ids.human_review, 'acknowledge_review');
await act('human_review', ids.human_review, 'resolve_review');

const before = await get('ticket', ids.ticket);
await act('ticket', ids.ticket, 'start');
assert.equal((await send('ticket', ids.ticket, payload('resolve', before.version), before.csrf)).data.outcome, 'stale');
await act('ticket', ids.ticket, 'acknowledge');
await act('ticket', ids.ticket, 'resolve');
await act('ticket', ids.ticket, 'close');
await act('ticket', ids.ticket, 'reopen');
const crm = await act('crm', ids.crm, 'request_retry', 'queued');
const processing = await act('routing', ids.processing, 'request_retry', 'queued');
assert.deepEqual((await get('notification', ids.secret_notice)).actions, []);
assert.deepEqual((await get('ticket', 42)).actions, []);
assert((await get('ticket', ids.ticket)).history.some(row => row.action === 'reopen' && row.outcome === 'completed'));
let throttled = false;
for (let attempt = 0; attempt < 21 && !throttled; attempt++) {
  const repeated = await send('approval', ids.approve, proposal, approve.csrf);
  assert([200, 429].includes(repeated.status));
  throttled = repeated.status === 429;
}
assert(throttled, 'Rapid action replays must be rate limited');

await writeFile(process.argv[3], JSON.stringify({ crm, processing, logged }));
assert.equal((await request('session', { method: 'DELETE' })).status, 204);
cookie = operatorCookie;
assert.equal((await request('session')).status, 401);
console.log(JSON.stringify({ recoveryRequests: { crm, processing }, verifiedActionEvents: logged.length, checksPassed: true }));
