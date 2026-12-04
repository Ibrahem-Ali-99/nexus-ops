import assert from 'node:assert/strict';
import { mkdir, readFile } from 'node:fs/promises';
import { chromium } from '../dashboard/node_modules/playwright-core/index.mjs';

const origin = process.env.NEXUS_DASHBOARD_URL || 'http://127.0.0.1:5690';
const directory = process.env.NEXUS_SCREENSHOTS || 'docs/phase-6c-2-screenshots';
const password = (await readFile(new URL('../.dashboard-local/operator-password.txt', import.meta.url), 'utf8')).trim();
const browser = await chromium.launch({
  executablePath: process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe',
  headless: true,
});
const exceptions = [], consoleErrors = [], responseErrors = [], captures = [];
await mkdir(directory, { recursive: true });
try {
  const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
  page.on('pageerror', error => exceptions.push(error.message));
  page.on('console', entry => {
    if (entry.type() === 'error' && !entry.text().includes('401')) consoleErrors.push(entry.text());
  });
  page.on('response', response => {
    const path = new URL(response.url()).pathname;
    if (response.status() >= 400 && path !== '/api/session') responseErrors.push([path, response.status()]);
  });
  await page.goto(origin + '/monitoring');
  await page.getByLabel('Operator password').fill(password);
  await page.getByRole('button', { name: 'Sign in' }).click();
  await page.getByRole('heading', { name: 'System Monitoring', exact: true }).waitFor();
  const nav = page.getByRole('navigation', { name: 'Monitoring views' });
  await page.getByLabel('Date range').selectOption('0');
  await page.getByLabel('Record origin').selectOption('all');
  const go = async (name, evidence) => {
    await nav.getByRole('link', { name, exact: true }).click();
    await page.getByRole('region', { name: evidence, exact: true }).waitFor();
  };
  const capture = async name => {
    await page.waitForLoadState('networkidle');
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), true, name);
    await page.screenshot({ path: directory + '/' + name + '.png', fullPage: true });
    captures.push(name);
  };

  await page.getByRole('region', { name: 'Backlog by eligibility' }).waitFor();
  await capture('desktop-health');
  await go('Performance','Latency percentiles');
  await capture('desktop-performance');
  await page.getByLabel('Record origin').selectOption('live');
  assert.match(await page.getByRole('region', { name: 'Latency percentiles' }).innerText(), /—/);
  await page.getByLabel('Record origin').selectOption('synthetic');
  await go('Failures','Failure investigation');
  await page.getByLabel('Stage').selectOption('crm');
  const failures = page.getByRole('region', { name: 'Failure investigation' });
  await failures.getByRole('cell', { name: /CRM synchronization/i }).first().waitFor();
  await capture('desktop-failures');
  const reference = failures.locator('tbody tr').first().getByRole('link').first();
  const trace = await reference.innerText();
  await reference.click();
  await page.getByRole('heading', { name: 'Trace ' + trace }).waitFor();
  await page.locator('.monitor-timeline li').first().waitFor();
  await capture('desktop-trace-detail');
  await go('Traces','Correlated business traces');
  await page.getByLabel('Correlation reference').fill('email:9999999999999999');
  await page.getByRole('button', { name: 'Search', exact: true }).click();
  await page.getByText('No traces match these filters.').waitFor();
  await page.getByLabel('Correlation reference').fill('');
  await page.getByRole('button', { name: 'Search', exact: true }).click();
  await page.getByRole('region', { name: 'Correlated business traces' }).waitFor();
  await capture('desktop-traces');
  await page.getByLabel('Record origin').selectOption('all');
  await go('Executions','Native n8n executions');
  await page.getByLabel('Execution state').selectOption('abandoned');
  await page.getByRole('region', { name: 'Native n8n executions' }).getByText('#1776', { exact: false }).first().waitFor();
  await capture('desktop-executions');
  await go('Incidents','Monitoring thresholds');
  await capture('desktop-incidents');
  await nav.getByRole('link', { name: 'Records', exact: true }).click();
  await page.locator('table.records tbody tr').first().waitFor();
  await capture('desktop-records');

  await page.setViewportSize({ width: 390, height: 844 });
  await page.getByRole('button', { name: 'Enable dark theme' }).click();
  await go('Health','Backlog by eligibility');
  await capture('mobile-health');
  await go('Performance','Latency percentiles');
  await capture('mobile-performance');
  await go('Failures','Failure investigation');
  await capture('mobile-failures');
  assert.deepEqual({ exceptions, consoleErrors, responseErrors }, { exceptions: [], consoleErrors: [], responseErrors: [] });
  console.log(JSON.stringify({ captures, exceptions, consoleErrors, responseErrors }));
} finally {
  await browser.close();
}
