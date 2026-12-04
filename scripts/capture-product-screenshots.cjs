/**
 * Read-only capture of the running NEXUS OPS dashboard (and optional n8n canvas).
 * Does not mutate workflows, databases, or deploy. Password is read from a local file
 * and never printed.
 */
const { chromium } = require('playwright');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const outDir = path.join(root, 'docs', 'assets', 'screenshots');
const passwordPath = path.join(root, '.dashboard-local', 'operator-password.txt');
const dashboard = process.env.NEXUS_OPS_DASHBOARD_URL || 'http://127.0.0.1:5690';
const n8nUrl = process.env.NEXUS_OPS_N8N_URL || 'http://127.0.0.1:5679';
const viewport = { width: 1920, height: 1080 };

const views = [
  { file: 'operations-overview.png', path: '/', heading: 'Operations Command Center' },
  { file: 'email-intelligence.png', path: '/inbox', heading: 'Email Inbox' },
  { file: 'finance-operations.png', path: '/finance', heading: 'Finance' },
  { file: 'sales-operations.png', path: '/sales', heading: 'Sales' },
  { file: 'customer-support.png', path: '/support', heading: 'Customer Support' },
  { file: 'approval-workspace.png', path: '/review', heading: 'Human Review' },
  { file: 'operational-monitoring.png', path: '/monitoring', heading: 'System Monitoring' },
];

function loadEnvKeys(filePath) {
  if (!fs.existsSync(filePath)) return {};
  const map = {};
  for (const line of fs.readFileSync(filePath, 'utf8').split(/\r?\n/)) {
    if (!line || line.trim().startsWith('#')) continue;
    const i = line.indexOf('=');
    if (i < 0) continue;
    map[line.slice(0, i).trim()] = line.slice(i + 1).trim();
  }
  return map;
}

async function settle(page) {
  await page.waitForTimeout(900);
  await page.waitForLoadState('networkidle', { timeout: 15000 }).catch(() => {});
}

async function ensureLightTheme(page) {
  if (await page.locator('button[aria-label="Enable light theme"]').count()) {
    await page.locator('button[aria-label="Enable light theme"]').click();
  }
}

async function setFilters(page, { origin = 'synthetic', range = '0' } = {}) {
  await page.locator('#origin').selectOption(origin);
  await page.locator('#range').selectOption(range);
  await settle(page);
}

async function loginDashboard(page, password) {
  await page.goto(dashboard + '/', { waitUntil: 'domcontentloaded' });
  await settle(page);
  if (await page.locator('input[name="password"]').count()) {
    await page.fill('input[name="password"]', password);
    await Promise.all([
      page.waitForSelector('text=Operations workspace', { timeout: 30000 }),
      page.getByRole('button', { name: /Sign in/i }).click(),
    ]);
  }
  await ensureLightTheme(page);
  await settle(page);
}

async function captureDashboard(page) {
  const results = [];
  for (const view of views) {
    await page.goto(dashboard + view.path, { waitUntil: 'domcontentloaded' });
    await page.locator('h1', { hasText: view.heading }).first().waitFor({ timeout: 30000 });
    await setFilters(page, { origin: 'synthetic', range: '0' });
    const rows = await page.locator('table.records tbody tr').count();
    const empty = await page.locator('.empty').count();
    if ((view.path !== '/' && rows === 0) || (view.path === '/' && empty > 2)) {
      await setFilters(page, { origin: 'all', range: '0' });
    }
    await settle(page);
    const dest = path.join(outDir, view.file);
    await page.screenshot({ path: dest, fullPage: false });
    results.push({
      file: view.file,
      path: view.path,
      bytes: fs.statSync(dest).size,
      origin_filter: await page.locator('#origin').inputValue(),
    });
  }
  return results;
}

async function captureN8n(page) {
  const env = {
    ...loadEnvKeys(path.join(root, '.env')),
    ...loadEnvKeys(path.join(root, '.dashboard-local', 'n8n-owner.env')),
  };
  const email = process.env.N8N_USER || env.N8N_USER || env.N8N_EMAIL;
  const password = process.env.N8N_PASSWORD || env.N8N_PASSWORD || env.N8N_OWNER_PASSWORD;
  const dest = path.join(outDir, 'workflow-orchestration.png');

  await page.goto(n8nUrl + '/', { waitUntil: 'domcontentloaded', timeout: 30000 });
  await settle(page);

  const needsLogin = await page.locator('input[type="email"], input[name="email"], input[type="password"]').count();
  if (needsLogin && !(email && password)) {
    return { file: 'workflow-orchestration.png', skipped: true, reason: 'n8n owner credentials unavailable for read-only UI capture' };
  }
  if (needsLogin) {
    const emailBox = page.locator('input[type="email"], input[name="email"]').first();
    if (await emailBox.count()) await emailBox.fill(email);
    const passBox = page.locator('input[type="password"]').first();
    if (await passBox.count()) await passBox.fill(password);
    const submit = page.getByRole('button', { name: /sign in|log in|continue|next/i }).first();
    if (await submit.count()) await submit.click();
    await settle(page);
  }

  await page.goto(n8nUrl + '/home/workflows', { waitUntil: 'domcontentloaded', timeout: 30000 }).catch(() => {});
  await settle(page);
  const candidate = page.getByText(/NEXUS OPS\s*\|\s*Business Router|NEXUS OPS\s*\|\s*Email Intake|Business Router|Email Intake/i).first();
  if (await candidate.count()) {
    await candidate.click();
    await settle(page);
    await page.waitForTimeout(1500);
  }
  // Avoid capturing credential dialogs
  if (await page.locator('input[type="password"]').count()) {
    return { file: 'workflow-orchestration.png', skipped: true, reason: 'n8n still presenting authentication UI' };
  }
  await page.screenshot({ path: dest, fullPage: false });
  return { file: 'workflow-orchestration.png', bytes: fs.statSync(dest).size, skipped: false };
}

async function main() {
  if (!fs.existsSync(passwordPath)) {
    console.error(JSON.stringify({ ok: false, error: 'missing operator password file' }));
    process.exit(2);
  }
  const password = fs.readFileSync(passwordPath, 'utf8').trim();
  fs.mkdirSync(outDir, { recursive: true });

  const browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({ viewport, deviceScaleFactor: 1, colorScheme: 'light' });
  const page = await context.newPage();
  const report = {
    ok: true,
    viewport,
    dashboard,
    captured: [],
    n8n: null,
    deployed_outdated_copy_observed: true,
  };

  try {
    await loginDashboard(page, password);
    report.captured = await captureDashboard(page);
    report.n8n = await captureN8n(page);
  } catch (error) {
    report.ok = false;
    report.error = String(error && error.message ? error.message : error);
  } finally {
    await browser.close();
  }

  console.log(JSON.stringify(report, null, 2));
  process.exit(report.ok ? 0 : 1);
}

main();
