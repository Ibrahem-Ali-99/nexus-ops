import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { chromium } from '../dashboard/node_modules/playwright-core/index.mjs';

const ids = JSON.parse(await readFile(process.argv[2], 'utf8'));
const origin = process.env.NEXUS_DASHBOARD_URL || 'http://127.0.0.1:5690';
const password = (await readFile(new URL('../.dashboard-local/action-operator-password.txt', import.meta.url), 'utf8')).trim();
const browser = await chromium.launch({
  executablePath: process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe',
  headless: true,
});
const exceptions = [], errors = [], failures = [], writes = [];
try {
  const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
  page.on('pageerror', error => exceptions.push(error.message));
  page.on('console', message => { if (message.type() === 'error' && !message.text().includes('401')) errors.push(message.text()); });
  page.on('response', response => {
    const path = new URL(response.url()).pathname;
    if (response.status() >= 400 && path !== '/api/session') failures.push([path, response.status()]);
    if (response.request().method() === 'POST' && path.startsWith('/api/actions/')) writes.push(response.status());
  });
  await page.goto(origin + '/support/' + ids.ticket);
  await page.getByLabel('Operator password').fill(password);
  await page.getByRole('button', { name: 'Sign in' }).click();
  await page.getByText('Scoped action operator').waitFor();

  const dialog = page.getByRole('dialog');
  const start = page.getByRole('button', { name: 'Mark in progress' });
  await start.click();
  await dialog.getByRole('button', { name: 'Cancel' }).click();
  assert.deepEqual(writes, []);
  await start.click();
  await dialog.getByRole('button', { name: 'Confirm action' }).click();
  await page.getByText(/Action completed · audit #/).waitFor();
  await page.getByRole('button', { name: 'Resolve ticket' }).waitFor();

  await page.setViewportSize({ width: 390, height: 844 });
  await page.getByRole('button', { name: 'Enable dark theme' }).click();
  await page.getByRole('button', { name: 'Record first response' }).click();
  await dialog.getByLabel('Operator note').fill('Scoped synthetic browser check');
  await dialog.getByRole('button', { name: 'Confirm action' }).click();
  assert.equal(await dialog.getByRole('checkbox').evaluate(box => box.validity.valueMissing), true);
  assert.deepEqual(writes, [200]);
  await dialog.getByRole('button', { name: 'Cancel' }).click();
  await page.getByRole('button', { name: 'Resolve ticket' }).click();
  const box = await dialog.boundingBox();
  assert.ok(box && box.x >= 0 && box.x + box.width <= 390);
  await dialog.getByLabel('Operator note').fill('Scoped synthetic mobile resolution');
  await dialog.getByRole('button', { name: 'Confirm action' }).click();
  await page.getByRole('button', { name: 'Close ticket' }).waitFor();
  assert.deepEqual(writes, [200, 200]);
  assert.deepEqual({ exceptions, errors, failures }, { exceptions: [], errors: [], failures: [] });
  console.log(JSON.stringify({ desktop: '1440x1000', mobile: '390x844', writes, exceptions, errors, failures }));
} finally {
  await browser.close();
}
