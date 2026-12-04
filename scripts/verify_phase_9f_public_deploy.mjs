#!/usr/bin/env node
/**
 * External verification of the Phase 9F public showcase.
 * Uses Playwright against the hosted URL only — no local API session.
 */
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');
const require = createRequire(path.join(ROOT, '.tools', 'package.json'));
const { chromium, devices } = require('playwright');
const BASE = new URL(process.env.NEXUS_SHOWCASE_URL || 'https://nexus-ops-xf9.pages.dev').origin;
const OUT_DIR = path.join(ROOT, 'eval', 'results', 'phase-9f-public-screenshots');
const REPORT = path.join(ROOT, 'eval', 'results', 'phase-9f-public-verification.json');

const FORBIDDEN_HOST_RE = /127\.0\.0\.1|localhost|0\.0\.0\.0|:5690|:5790|:5780|nexus-ops-postgres|espocrm|ollama:|n8n:/i;

fs.mkdirSync(OUT_DIR, { recursive: true });

function check(name, ok, detail = '') {
  return { name, ok: Boolean(ok), detail: String(detail || '') };
}

async function measure(page, url) {
  const started = Date.now();
  const response = await page.goto(url, { waitUntil: 'networkidle', timeout: 60000 });
  const elapsed = Date.now() - started;
  return { response, elapsed, status: response?.status() ?? 0 };
}

async function main() {
  const checks = [];
  const requests = [];
  const assetFailures = [];
  const performance = {};
  const browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({
    viewport: { width: 1440, height: 900 },
    ignoreHTTPSErrors: false,
  });
  const page = await context.newPage();

  page.on('request', (req) => {
    requests.push({ url: req.url(), method: req.method() });
  });
  page.on('requestfailed', (req) => assetFailures.push(req.url()));
  page.on('response', (res) => { if (res.status() >= 400) assetFailures.push(res.url()); });

  try {
    const home = await measure(page, BASE + '/');
    performance.home_networkidle_ms = home.elapsed;
    performance.home_status = home.status;
    checks.push(check('https_home', BASE.startsWith('https://') && home.status === 200, `${home.status} in ${home.elapsed}ms`));

    await page.waitForSelector('.showcase-banner', { timeout: 30000 });
    const banner = await page.locator('.showcase-banner').innerText();
    checks.push(check('disclosure_banner', /precomputed/i.test(banner) && /live AI workflows/i.test(banner), banner.slice(0, 220)));
    checks.push(check('dark_mode_default', await page.locator('html').getAttribute('data-theme') === 'dark', await page.locator('html').getAttribute('data-theme')));
    await page.screenshot({ path: path.join(OUT_DIR, 'desktop-overview.png'), fullPage: true });

    const github = page.locator('.showcase-links a', { hasText: 'GitHub' });
    const ci = page.locator('.showcase-links a', { hasText: 'CI results' });
    const acceptance = page.locator('.showcase-links a', { hasText: 'Acceptance evidence' });
    checks.push(check('link_github', (await github.getAttribute('href') || '').includes('github.com/Ibrahem-Ali-99/nexus-ops')));
    checks.push(check('link_ci', (await ci.getAttribute('href') || '').includes('/actions')));
    checks.push(check('link_acceptance', (await acceptance.getAttribute('href') || '').includes('phase-9c-end-to-end-acceptance')));

    // Filters + overview metrics
    await page.selectOption('#origin', 'all');
    await page.selectOption('#range', '0');
    await page.waitForSelector('.metrics .metric, .message.error', { timeout: 20000 });
    let metricCount = await page.locator('.metrics .metric').count();
    checks.push(check('filters_origin_days', metricCount >= 1, `origin=all days=0 metrics=${metricCount}`));
    checks.push(check('analytics_chart', await page.locator('svg.trend-chart circle').count() > 0));
    await page.selectOption('#origin', 'synthetic');
    await page.waitForTimeout(1200);
    await page.waitForSelector('.metrics .metric, .message.error, .empty', { timeout: 20000 });
    metricCount = await page.locator('.metrics .metric').count();
    checks.push(check('filters_synthetic', metricCount >= 1 || (await page.locator('.panel').count()) > 0, `synthetic metrics=${metricCount}`));
    await page.screenshot({ path: path.join(OUT_DIR, 'desktop-filtered-synthetic.png'), fullPage: true });

    // Navigation routes
    for (const route of ['/inbox', '/finance', '/sales', '/support', '/review', '/monitoring', '/audit']) {
      const nav = await measure(page, BASE + route);
      performance[`route_${route.slice(1) || 'home'}_ms`] = nav.elapsed;
      // Some empty filters may show empty states; errors are failures.
      const hasShell = await page.locator('.shell').count();
      checks.push(check(`route_${route.slice(1)}`, nav.status === 200 && hasShell > 0, `${nav.status} shell=${hasShell} ${nav.elapsed}ms`));
    }

    // Record detail if available
    await page.goto(BASE + '/finance', { waitUntil: 'networkidle' });
    await page.selectOption('#origin', 'all');
    await page.selectOption('#range', '0');
    await page.waitForFunction(() => {
      const loading = [...document.querySelectorAll('.empty')].some((el) => /Loading report/i.test(el.textContent || ''));
      if (loading) return false;
      return Boolean(document.querySelector('table.records a.record-link'))
        || [...document.querySelectorAll('.empty')].some((el) => /No records match/i.test(el.textContent || ''))
        || Boolean(document.querySelector('.message.error'));
    }, { timeout: 20000 });
    const recordLink = page.locator('table.records a.record-link').first();
    if (await recordLink.count()) {
      await Promise.all([
        page.waitForURL(/\/finance\/\d+/, { timeout: 20000 }),
        recordLink.click(),
      ]);
      await page.waitForSelector('.properties', { timeout: 20000 });
      const detail = await page.locator('.properties').count();
      checks.push(check('record_detail', detail > 0, page.url()));
      await page.screenshot({ path: path.join(OUT_DIR, 'desktop-finance-detail.png'), fullPage: true });
    } else {
      const body = (await page.locator('.content').innerText()).slice(0, 240);
      checks.push(check('record_detail', false, 'no finance record links visible: ' + body));
    }

    // Monitoring / traces area
    await page.goto(BASE + '/monitoring', { waitUntil: 'networkidle' });
    await page.selectOption('#origin', 'all').catch(() => {});
    await page.selectOption('#range', '0').catch(() => {});
    await page.waitForTimeout(1000);
    const monitoringPanels = await page.locator('.panel').count();
    checks.push(check('monitoring_panels', monitoringPanels > 0, `panels=${monitoringPanels}`));
    await page.screenshot({ path: path.join(OUT_DIR, 'desktop-monitoring.png'), fullPage: true });

    await page.getByRole('link', { name: 'Traces', exact: true }).click();
    const trace = page.getByRole('region', { name: 'Correlated business traces' })
      .getByRole('link', { name: 'email:146', exact: true });
    await trace.or(page.locator('.message.error').first()).waitFor();
    if (await trace.count()) {
      await trace.click();
      await page.locator('.monitor-timeline li, .message.error').first().waitFor();
    }
    checks.push(check('execution_trace_timeline', await page.locator('.monitor-timeline li').count() > 0, page.url()));
    await page.screenshot({ path: path.join(OUT_DIR, 'desktop-execution-trace.png'), fullPage: true });

    const approval = await measure(page, BASE + '/review/approval/42');
    const history = page.locator('.panel').filter({ has: page.getByRole('heading', { name: 'Approval / action history' }) });
    await history.waitFor();
    checks.push(check('approval_history_panel', approval.status === 200 && await history.isVisible(), page.url()));
    await page.getByRole('button', { name: /Approval history/ }).click();
    const approvalEvent = page.locator('.timeline li').filter({ hasText: 'Approved' }).first();
    await approvalEvent.or(page.locator('.message.error').first()).waitFor();
    checks.push(check('approval_history_entries', await approvalEvent.isVisible(), page.url()));
    checks.push(check('mutation_controls_disabled', await history.getByRole('button').count() === 0));
    await page.screenshot({ path: path.join(OUT_DIR, 'desktop-approval-detail.png'), fullPage: true });

    // Mobile viewport
    await context.close();
    const mobile = await browser.newContext({
      ...devices['iPhone 13'],
    });
    const mpage = await mobile.newPage();
    const mobReqs = [];
    mpage.on('request', (req) => mobReqs.push({ url: req.url(), method: req.method() }));
    mpage.on('requestfailed', (req) => assetFailures.push(req.url()));
    mpage.on('response', (res) => { if (res.status() >= 400) assetFailures.push(res.url()); });
    const mob = await measure(mpage, BASE + '/');
    performance.mobile_home_networkidle_ms = mob.elapsed;
    await mpage.waitForSelector('.showcase-banner', { timeout: 30000 });
    await mpage.screenshot({ path: path.join(OUT_DIR, 'mobile-overview.png'), fullPage: true });
    checks.push(check('mobile_responsive', mob.status === 200 && (await mpage.locator('.showcase-banner').count()) > 0, `${mob.status} ${mob.elapsed}ms`));
    await mpage.goto(BASE + '/inbox', { waitUntil: 'networkidle' });
    checks.push(check('mobile_route_inbox', (await mpage.locator('.shell').count()) > 0, mpage.url()));
    await mpage.screenshot({ path: path.join(OUT_DIR, 'mobile-inbox.png'), fullPage: true });
    requests.push(...mobReqs);
    await mobile.close();

    // Fixture endpoints
    for (const asset of ['/showcase-data/meta.json', '/showcase-data/manifest.json']) {
      const res = await fetch(BASE + asset);
      checks.push(check(`asset_${asset.split('/').pop()}`, res.ok, `${res.status}`));
    }

    const network = requests.filter(({ url }) => /^https?:/.test(url));
    const external = network.filter(({ url }) => new URL(url).origin !== BASE);
    checks.push(check('no_local_infrastructure_requests', !network.some(({ url }) => FORBIDDEN_HOST_RE.test(url)), `scanned=${network.length}`));
    checks.push(check('same_origin_only', external.length === 0, `external=${external.length}`));
    checks.push(check('no_api_or_write_requests', network.every(({ url, method }) =>
      !new URL(url).pathname.startsWith('/api/') && /^(GET|HEAD)$/.test(method))));
    checks.push(check('no_failed_browser_assets', assetFailures.length === 0, assetFailures.slice(0, 5).join(' | ')));
  } catch (error) {
    checks.push(check('browser_suite_completed', false, error.message));
  } finally {
    await browser.close().catch(() => {});
  }

  // Meta JSON content assertions
  const meta = await (await fetch(BASE + '/showcase-data/meta.json')).json();
  checks.push(check('meta_live_ai_false', meta?.source?.live_ai_workflows === false));
  checks.push(check('meta_disclosure', /precomputed/i.test(meta?.disclosure || '') && /live AI/i.test(meta?.disclosure || '')));

  const failed = checks.filter((c) => !c.ok);
  const report = {
    phase: '9F',
    kind: 'public_deploy_verification',
    generated_at: new Date().toISOString(),
    url: BASE,
    ok: failed.length === 0,
    passed: checks.filter((c) => c.ok).length,
    failed: failed.length,
    performance,
    screenshots_dir: path.relative(ROOT, OUT_DIR).replaceAll('\\', '/'),
    checks,
    request_count: requests.length,
    note: 'Browser verification against the public static host. Timings include Playwright network-idle settling.',
  };
  fs.writeFileSync(REPORT, JSON.stringify(report, null, 2) + '\n');
  console.log(JSON.stringify({ ok: report.ok, passed: report.passed, failed: report.failed, url: BASE, report: path.relative(ROOT, REPORT), performance }, null, 2));
  if (failed.length) {
    for (const row of failed) console.error(`FAIL ${row.name}: ${row.detail}`);
    process.exit(1);
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
