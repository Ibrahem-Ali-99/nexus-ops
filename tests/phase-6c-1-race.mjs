import assert from 'node:assert/strict';
import { access, readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { setTimeout } from 'node:timers/promises';

const ids = JSON.parse(await readFile(process.argv[2], 'utf8'));
const password = (await readFile(new URL('../.dashboard-local/action-operator-password.txt', import.meta.url), 'utf8')).trim();
const origin = 'http://127.0.0.1:5690';
const login = await fetch(origin + '/api/session', {
  method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json' },
  body: JSON.stringify({ password }),
});
assert.equal(login.status, 204);
const cookie = login.headers.get('set-cookie').split(';')[0];
const path = origin + '/api/actions/approval/' + ids.race;
const record = await (await fetch(path, { headers: { Cookie: cookie } })).json();
assert(record.version && record.csrf);
if (process.argv[3]) {
  const deadline = Date.now() + 40_000;
  while (!(await access(process.argv[3]).then(() => true, () => false))) {
    assert(Date.now() < deadline, 'Race coordinator did not release the dashboard submission');
    await setTimeout(75);
  }
}
const started = new Date().toISOString();
const response = await fetch(path, {
  method: 'POST', headers: { Cookie: cookie, Origin: origin, 'Content-Type': 'application/json', 'X-Nexus-CSRF': record.csrf },
  body: JSON.stringify({ action: 'approve', version: record.version, request_key: randomUUID(), note: 'Synthetic simultaneous decision', confirmed: true }),
});
const result = await response.json();
assert([200, 409].includes(response.status), JSON.stringify(result));
assert(['completed', 'terminal'].includes(result.outcome), JSON.stringify(result));
console.log(JSON.stringify({ started, finished: new Date().toISOString(), status: response.status, outcome: result.outcome }));
await fetch(origin + '/api/session', { method: 'DELETE', headers: { Cookie: cookie, Origin: origin } });
