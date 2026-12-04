'use strict';

/**
 * Provision isolated EspoCRM API user after fresh container install.
 * Uses admin username/password from environment (never logged).
 */
import { writeFileSync } from 'node:fs';

const base = (process.env.INTEGRATION_7B3E_ESPO_BASE || 'http://espocrm-7b3e/api/v1').replace(/\/$/, '');
const adminUser = process.env.INTEGRATION_7B3E_ADMIN_USER || 'integration_admin';
const adminPass = process.env.INTEGRATION_7B3E_ADMIN_PASSWORD || '';
const apiUserName = process.env.INTEGRATION_7B3E_API_USER || 'nexus_ops_7b3e_api';
const apiKey = process.env.INTEGRATION_7B3E_ESPO_API_KEY || '';
const out = process.env.INTEGRATION_7B3E_BOOTSTRAP_OUT || '/tmp/phase-7b-3e-1-espocrm-bootstrap.json';

function basicAuth(user, pass) {
  return `Basic ${Buffer.from(`${user}:${pass}`, 'utf8').toString('base64')}`;
}

async function request(method, path, body, headers = {}) {
  const url = `${base}${path}`;
  const init = { method, headers: { 'content-type': 'application/json', ...headers } };
  if (body !== undefined) init.body = JSON.stringify(body);
  const res = await fetch(url, init);
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch { json = { raw: text.slice(0, 500) }; }
  return { httpStatus: res.status, body: json };
}

export async function bootstrap() {
  const report = { phase: '7B.3E.1', base, steps: [], ready: false };
  if (!adminPass || !apiKey) {
    report.blocker = 'Missing INTEGRATION_7B3E_ADMIN_PASSWORD or INTEGRATION_7B3E_ESPO_API_KEY';
    writeFileSync(out, `${JSON.stringify(report, null, 2)}\n`);
    return report;
  }

  const auth = { Authorization: basicAuth(adminUser, adminPass) };
  const appUser = await request('GET', '/App/user', undefined, auth);
  report.steps.push({ id: 'admin_app_user', httpStatus: appUser.httpStatus, type: appUser.body?.user?.type || appUser.body?.type });
  if (appUser.httpStatus !== 200) {
    report.blocker = 'Admin authentication against isolated EspoCRM failed; manual UI bootstrap required.';
    writeFileSync(out, `${JSON.stringify(report, null, 2)}\n`);
    return report;
  }

  const roleList = await request('GET', '/Role?maxSize=5', undefined, { 'X-Api-Key': apiKey, Authorization: auth.Authorization });
  report.steps.push({ id: 'role_probe_with_preset_key', httpStatus: roleList.httpStatus });

  const userCreate = await request('POST', '/User', {
    userName: apiUserName,
    type: 'api',
    firstName: 'NEXUS',
    lastName: '7B3E API',
    isActive: true,
    authMethod: 'ApiKey',
    apiKey,
    rolesIds: [],
    rolesNames: {},
  }, auth);
  report.steps.push({ id: 'create_api_user', httpStatus: userCreate.httpStatus, userId: userCreate.body?.id || null });

  const apiProbe = await request('GET', '/App/user', undefined, { 'X-Api-Key': apiKey });
  report.steps.push({ id: 'api_user_app_user', httpStatus: apiProbe.httpStatus, userName: apiProbe.body?.user?.userName || apiProbe.body?.userName });
  report.ready = apiProbe.httpStatus === 200;
  writeFileSync(out, `${JSON.stringify(report, null, 2)}\n`);
  return report;
}

if (import.meta.url === `file://${process.argv[1]?.replace(/\\/g, '/')}`) {
  bootstrap().then((r) => process.exit(r.ready ? 0 : 1));
}