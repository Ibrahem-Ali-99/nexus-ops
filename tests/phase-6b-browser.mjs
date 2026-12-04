import assert from 'node:assert/strict';
import { mkdir, readFile } from 'node:fs/promises';
import { chromium } from '../dashboard/node_modules/playwright-core/index.mjs';

const output = process.env.NEXUS_SCREENSHOTS || 'docs/phase-6b-screenshots';
const url = process.env.NEXUS_DASHBOARD_URL || 'http://127.0.0.1:5690';
const browser = await chromium.launch({
  executablePath: process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe',
  headless: true,
});
const password = (await readFile(new URL('../.dashboard-local/operator-password.txt', import.meta.url), 'utf8')).trim();
const titles = [
  ['', 'Overview', 'Operations Command Center'],
  ['inbox', 'Email Inbox', 'Email Inbox'],
  ['finance', 'Finance', 'Finance'],
  ['sales', 'Sales', 'Sales'],
  ['support', 'Customer Support', 'Customer Support'],
  ['review', 'Human Review', 'Human Review'],
  ['monitoring', 'System Monitoring', 'System Monitoring'],
  ['audit', 'Audit Log', 'Audit Log'],
];
const exceptions = [], consoleErrors = [], badResponses = [], captures = [];
await mkdir(output, { recursive: true });
try {
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, deviceScaleFactor: 1 });
  const page = await context.newPage();
  page.on('pageerror', error => exceptions.push(error.message));
  page.on('console', line => { if (line.type() === 'error') consoleErrors.push(line.text()); });
  page.on('response', response => {
    if (response.status() >= 400 && !response.url().endsWith('/api/session')) badResponses.push([response.status(), new URL(response.url()).pathname]);
  });
  await page.goto(url, { waitUntil: 'networkidle' });
  await page.getByLabel('Operator password').fill(password);
  await page.getByRole('button', { name: 'Sign in' }).click();
  await page.locator('.metric-value').first().waitFor();
  assert.equal(await page.getByLabel('Record origin').inputValue(), 'live');
  assert.equal(await page.locator('.metric-value').first().textContent(), '2');
  await page.getByText('Last refreshed', { exact: false }).waitFor();
  await page.getByLabel('Date range').selectOption('0');
  await page.waitForLoadState('networkidle');

  async function chooseOrigin(origin) {
    if (await page.getByLabel('Record origin').inputValue() === origin) return;
    await page.getByLabel('Record origin').selectOption(origin);
    await page.waitForLoadState('networkidle');
  }

  async function show(route, label, heading) {
    const destination = '/' + route;
    await page.getByRole('navigation').getByRole('link', { name: label, exact: true }).click();
    assert.equal(new URL(page.url()).pathname, destination);
    assert.equal(await page.locator('h1').textContent(), heading);
    if (route) {
      await page.locator('table.records').waitFor();
      assert.ok(await page.locator('table.records tbody tr').count());
    } else {
      await page.locator('.metric-value').first().waitFor();
    }
  }

  for (const layout of ['desktop', 'mobile']) {
    if (layout === 'mobile') {
      await page.getByRole('button', { name: 'Enable dark theme' }).click();
      await page.setViewportSize({ width: 390, height: 844 });
    }
    for (const [route, label, heading] of titles) {
      await chooseOrigin(route === 'finance' ? 'synthetic' : 'live');
      await show(route, label, heading);
      if (route === 'monitoring') await page.getByRole('region', { name: 'Service reachability' }).getByText('Dashboard API').waitFor();
      const width = await page.evaluate(() => [document.documentElement.scrollWidth, innerWidth]);
      assert.equal(width[0], width[1], route + ' overflows the viewport');
      const file = output + '/' + layout + '-' + (route || 'overview') + '.png';
      await page.screenshot({ path: file, fullPage: true });
      captures.push(file);
    }
  }

  await page.setViewportSize({ width: 1440, height: 1000 });
  await page.getByRole('button', { name: 'Enable light theme' }).click();
  await show('inbox', 'Email Inbox', 'Email Inbox');
  await page.getByRole('link', { name: 'Email #211' }).click();
  await page.getByRole('link', { name: '#42', exact: true }).click();
  assert.equal(new URL(page.url()).pathname, '/support/42');
  await page.getByRole('button', { name: 'Drafts 1' }).click();
  await page.getByText('Thank you for contacting support.', { exact: false }).waitFor();
  await page.screenshot({ path: output + '/desktop-support-detail.png', fullPage: true });
  captures.push(output + '/desktop-support-detail.png');
  await page.reload({ waitUntil: 'networkidle' });
  await page.getByRole('heading', { name: 'Ticket #42', exact: true }).waitFor();

  await chooseOrigin('synthetic');
  await show('finance', 'Finance', 'Finance');
  await page.getByRole('button', { name: 'Next page' }).click();
  await page.getByText('Page 2', { exact: true }).waitFor();
  await page.getByLabel('Search records').fill('INV-5D4-TESTX-0011');
  await page.getByRole('link', { name: 'Invoice #102' }).click();
  await page.getByRole('button', { name: /^Line items/ }).click();
  await page.getByRole('region', { name: 'Extracted invoice lines' }).waitFor();
  await page.screenshot({ path: output + '/desktop-invoice-detail.png', fullPage: true });
  captures.push(output + '/desktop-invoice-detail.png');

  const failure = '**/api/workspace/invoice?**';
  await page.route(failure, route => route.fulfill({
    status: 503, contentType: 'application/json', body: JSON.stringify({ detail: 'Reporting database is temporarily unavailable.' }),
  }));
  await page.getByRole('navigation').getByRole('link', { name: 'Finance', exact: true }).click();
  await page.getByRole('alert').getByText('Reporting database is temporarily unavailable.').waitFor();
  await page.unroute(failure);
  await page.getByRole('button', { name: 'Try again' }).click();
  await page.locator('table.records').waitFor();
  await page.getByRole('button', { name: 'Sign out' }).click();
  await page.getByRole('heading', { name: 'Operator sign-in' }).waitFor();
  assert.deepEqual(exceptions, []);
  assert.deepEqual(badResponses, [[503, '/api/workspace/invoice']]);
  assert.equal(consoleErrors.filter(line => !/401|503/.test(line)).length, 0, consoleErrors.join(' | '));
  console.log(JSON.stringify({ screenshots: captures.length, desktop: '1440x1000', mobile: '390x844', exceptions, expectedApiFailures: badResponses.length }));
} finally {
  await browser.close();
}
