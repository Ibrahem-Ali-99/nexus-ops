import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { createRoot } from 'react-dom/client';
import {
  Activity, ArrowRight, Bell, ChartNoAxesCombined, ChevronRight, CircleHelp, ClipboardCheck,
  Clock3, Database, FileClock, Files, Headset, Inbox, LayoutDashboard, LockKeyhole,
  LogOut, Moon, RefreshCw, ShieldCheck, Sun, Workflow,
} from 'lucide-react';
import { api, ApiError, AppLink, Badge, countFormat, display, formatTime, Panel, QueryState, statusTone, useQuery } from './ui';
import { BusinessPage, pages, recordPath } from './workspace';
import { Monitoring, monitoringSections } from './monitoring';
import { isShowcase, loadShowcaseMeta, type ShowcaseMeta } from './showcase';
import './style.css';

type Group = { metric: string; status: string; origin: string; count: number };
type Deadline = { record_id: number; origin: string; priority: string; milestone: string; due_at: string; overdue: boolean };
type Overview = {
  groups: Group[]; trend: { day: string; count: number }[]; deadlines: Deadline[];
  overdue: { tickets: number; milestones: number }; delivery: { state: string; count: number }[];
  snapshot: { refreshed_at: string; latest_at: string | null };
};
type ActivityItem = { metric: string; record_id: number; occurred_at: string; origin: string; status: string };
const dayLabel = new Intl.DateTimeFormat('en', { month: 'short', day: 'numeric', timeZone: 'UTC' });

function Brand() {
  return <div className="brand"><div className="brand-icon"><Workflow size={22} /></div><div>NEXUS OPS<span>{isShowcase ? 'Public showcase' : 'Operations workspace'}</span></div></div>;
}

function ShowcaseBanner({ meta }: { meta?: ShowcaseMeta }) {
  if (!isShowcase) return null;
  const disclosure = meta?.disclosure
    || 'This public environment uses precomputed, sanitized business records. It does not execute live AI workflows.';
  const links = meta?.links || {
    github: 'https://github.com/Ibrahem-Ali-99/nexus-ops',
    ci: 'https://github.com/Ibrahem-Ali-99/nexus-ops/actions',
    acceptance: 'https://github.com/Ibrahem-Ali-99/nexus-ops/blob/main/docs/phase-9c-end-to-end-acceptance.md',
  };
  return <aside className="showcase-banner" role="note">
    <ShieldCheck size={16} />
    <div>
      <strong>Precomputed showcase</strong>
      <p>{disclosure}</p>
      <p className="showcase-links">
        <a href={links.github} target="_blank" rel="noreferrer">GitHub</a>
        <a href={links.ci} target="_blank" rel="noreferrer">CI results</a>
        <a href={links.acceptance} target="_blank" rel="noreferrer">Acceptance evidence</a>
      </p>
    </div>
  </aside>;
}

function Trend({ trend }: { trend: Overview['trend'] }) {
  if (!trend.length) return <div className="empty">No incoming email for this selection.</div>;
  const first = Date.parse(trend[0].day), last = Date.parse(trend[trend.length - 1].day);
  const dayMs = 86400000;
  const length = Math.round((last - first) / dayMs) + 1;
  const ticks = Math.min(6, Math.max(2, length));
  const counts = new Map(trend.map(point => [point.day, point.count]));
  const series = length <= 366 ? Array.from({ length }, (_, index) => {
    const day = new Date(first + index * dayMs).toISOString().slice(0, 10);
    return { day, count: counts.get(day) || 0 };
  }) : trend;
  const peak = Math.max(4, ...trend.map(point => point.count));
  const span = Math.max(1, last - first);
  const x = (day: string) => last === first ? 334 : 38 + (Date.parse(day) - first) * 592 / span;
  const y = (count: number) => 153 - (125 * count / peak);
  const points = series.map(point => [x(point.day), y(point.count)]);
  const line = points.map(([left, top]) => left + ',' + top).join(' ');
  return <svg className="trend-chart" viewBox="0 0 650 186" role="img" aria-label={'Incoming email by day: ' + trend.map(point => point.day + ', ' + point.count).join('; ')}>
    {[0, 1, 2, 3, 4].map(i => <g key={i}><line x1="38" x2="630" y1={y(peak * i / 4)} y2={y(peak * i / 4)} /><text x="8" y={y(peak * i / 4) + 4}>{Math.round(peak * i / 4)}</text></g>)}
    {points.length > 1 && <><polygon points={points[0][0] + ',153 ' + line + ' ' + points[points.length - 1][0] + ',153'} /><polyline points={line} /></>}
    {points.map(([left, top], i) => series[i].count > 0 && <circle key={series[i].day} cx={left} cy={top} r="4"><title>{series[i].day + ' · ' + series[i].count + ' emails'}</title></circle>)}
    {Array.from({ length: last === first ? 1 : ticks }, (_, i) => <text key={i} textAnchor={i === 0 ? 'start' : i === ticks - 1 ? 'end' : 'middle'} x={last === first ? 312 : 38 + i * 592 / (ticks - 1)} y="176">{dayLabel.format(new Date(first + (last - first) * i / (ticks - 1)))}</text>)}
  </svg>;
}

function Distribution({ data }: { data: { status: string; count: number }[] }) {
  return data.length ? <div className="distribution">{data.map(({ status, count }) =>
    <div className="distribution-row" key={status}><div><span>{display(status)}</span><strong>{countFormat.format(count)}</strong></div>
      <svg viewBox="0 0 100 5" preserveAspectRatio="none" aria-hidden="true"><rect width="100" height="5" rx="2" className="bar-track" /><rect width={100 * count / data[0].count} height="5" rx="2" className={'bar-fill ' + statusTone(status)} /></svg></div>
  )}</div> : <div className="empty">No matching records.</div>;
}

function LoginScreen({ onLogin }: { onLogin: () => void }) {
  const [pending, setPending] = useState(false);
  const [error, setError] = useState('');
  async function signIn(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const password = new FormData(form).get('password');
    setPending(true); setError('');
    try {
      await api('session', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ password }) });
      form.reset(); onLogin();
    } catch (problem) {
      setError(problem instanceof Error ? problem.message : 'Sign-in failed.');
    } finally { setPending(false); }
  }
  return <main className="login"><div className="login-card"><Brand /><LockKeyhole className="login-lock" size={24} /><h1>Operator sign-in</h1>
    <p>Sign in to the local Operations Command Center.</p>
    <form onSubmit={signIn}><label htmlFor="password">Operator password</label><input id="password" name="password" type="password" required maxLength={256} autoComplete="current-password" />
      {error && <p className="message error" role="alert">{error}</p>}
      <button className="primary" disabled={pending}>{pending ? 'Signing in…' : 'Sign in'} <ArrowRight size={17} /></button></form>
  </div></main>;
}


const navigation = [
  { route: '', name: 'Overview', icon: LayoutDashboard },
  { route: 'inbox', name: pages.inbox.title, icon: Inbox },
  { route: 'finance', name: pages.finance.title, icon: Files },
  { route: 'sales', name: pages.sales.title, icon: ChartNoAxesCombined },
  { route: 'support', name: pages.support.title, icon: Headset },
  { route: 'review', name: pages.review.title, icon: ClipboardCheck },
  { route: 'monitoring', name: pages.monitoring.title, icon: Activity },
  { route: 'audit', name: pages.audit.title, icon: FileClock },
];

function ClassificationChart({ data }: { data: { status: string; count: number }[] }) {
  const total = data.reduce((sum, row) => sum + row.count, 0);
  if (!total) return <div className="empty">No matching classifications.</div>;
  let offset = 0;
  const parts = data.map((row, index) => {
    const width = row.count * 100 / total;
    const part = <circle key={row.status} className={'segment-' + index % 6} cx="50" cy="50" r="40" pathLength="100"
      strokeDasharray={width + ' ' + (100 - width)} strokeDashoffset={100 - offset} />;
    offset += width;
    return part;
  });
  return <div className="classification-chart"><svg viewBox="0 0 100 100" role="img" aria-label={total + ' classifications'}>
    {parts}<text x="50" y="50" textAnchor="middle" dominantBaseline="central">{total}</text></svg>
    <ul>{data.map((row,index) => <li key={row.status}><i className={'segment-' + index % 6} />{row.status === 'sales' ? 'Sales' : row.status === 'support' ? 'Support' : display(row.status)}<strong>{row.count}</strong></li>)}</ul></div>;
}

function OverviewPage({ base, refresh, expire, reload }: { base: string; refresh: number; expire: () => void; reload: () => void }) {
  const response = useQuery<Overview>('overview?' + base, refresh, expire);
  const activity = useQuery<{items: ActivityItem[]}>('activity?' + base + '&limit=6', refresh, expire);
  if (!response.data) return <Panel title="Overview"><QueryState error={response.error} retry={reload} /></Panel>;
  const data = response.data;
  const total = (metric: string, state?: string) => data.groups.filter(row => row.metric === metric && (!state || row.status === state)).reduce((sum, row) => sum + row.count, 0);
  function breakdown(metric: string) {
    const list = new Map<string, number>();
    data.groups.filter(row => row.metric === metric).forEach(row => list.set(row.status, (list.get(row.status) || 0) + row.count));
    return [...list].map(([status, count]) => ({ status, count })).sort((a, b) => b.count - a.count || a.status.localeCompare(b.status));
  }
  const metrics = [
    { title: 'Incoming emails', value: total('email'), detail: total('classification') + ' classified', icon: Inbox, tone: 'violet', path: '/inbox' },
    { title: 'Qualified opportunities', value: total('sales', 'qualified'), detail: total('sales') + (total('sales') === 1 ? ' sales inquiry' : ' sales inquiries'), icon: ChartNoAxesCombined, tone: 'blue', path: '/sales' },
    { title: 'Recorded invoices', value: total('invoices'), detail: total('invoices', 'matched') + ' matched', icon: Files, tone: 'green', path: '/finance' },
    { title: 'Support tickets', value: total('support'), detail: total('support_priority', 'critical') + ' critical', icon: Headset, tone: 'orange', path: '/support' },
  ];
  const topicLinks: Record<string,string> = { email:'email',sales:'sale',support:'ticket',invoices:'invoice',approvals:'approval',crm:'crm',notifications:'notification' };
  return <>
    <div className="freshness"><Clock3 size={14} /> Last refreshed {formatTime(data.snapshot.refreshed_at)} <span>Latest record {formatTime(data.snapshot.latest_at)}</span></div>
    <div className="metrics">{metrics.map(({ title, value, detail, icon: Icon, tone, path }) => <AppLink to={path} className="metric panel" key={title}>
      <div className={'metric-icon ' + tone}><Icon size={19} /></div><div className="metric-title">{title}</div><div className="metric-value">{countFormat.format(value)}</div><p>{detail}</p>
    </AppLink>)}</div>
    <div className="grid lead-grid">
      <Panel title="Email volume" note="Received messages by day"><Trend trend={data.trend} /></Panel>
      <Panel title="Classification distribution"><ClassificationChart data={breakdown('classification')} /></Panel>
    </div>
    <div className="grid thirds overview-summary">
      <Panel title="Business outcomes" note={total('approvals', 'pending') + ' pending approvals'} extra={<AppLink className="record-link" to="/review">Review <ArrowRight size={13} /></AppLink>}>
        <Distribution data={breakdown('routing').slice(0, 4)} />
      </Panel>
      <Panel title="SLA deadlines" note={data.overdue.tickets + (data.overdue.tickets === 1 ? ' overdue ticket' : ' overdue tickets') + ' · ' + data.overdue.milestones + (data.overdue.milestones === 1 ? ' overdue milestone' : ' overdue milestones')} extra={<AppLink className="record-link" to="/support">Support <ArrowRight size={13} /></AppLink>}>
        {data.deadlines.length ? <ul className="overview-list">{data.deadlines.slice(0, 4).map(row => <li key={row.record_id + row.milestone}>
          <AppLink className="record-link" to={'/support/' + row.record_id}>#{row.record_id} {display(row.milestone)}</AppLink><span>{formatTime(row.due_at)}</span><Badge value={row.overdue ? 'overdue' : 'pending'} />
        </li>)}</ul> : <div className="empty">No outstanding deadlines.</div>}
      </Panel>
      <Panel title="Notification dispatch" note={total('crm','succeeded') + ' successful CRM queue records'} extra={<Bell size={17} />}>
        {data.delivery.length ? <ul className="services">{data.delivery.map(row => <li key={row.state}><Badge value={row.state} /><strong>{row.count}</strong></li>)}</ul>
          : <div className="empty">No outbox records in this selection.</div>}
        <AppLink className="record-link panel-link" to="/monitoring">System Monitoring <ArrowRight size={13} /></AppLink>
      </Panel>
    </div>
    <Panel title="Recent business activity" extra={<AppLink to="/audit" className="record-link">Audit Log <ArrowRight size={13} /></AppLink>}>
      {activity.data ? activity.data.items.length ? <ul className="overview-list activity-preview">{activity.data.items.map(row => {
        const path = recordPath(topicLinks[row.metric],row.record_id);
        return <li key={row.metric + row.record_id}><span>{path ? <AppLink to={path} className="record-link">{display(row.metric)} #{row.record_id}</AppLink> : display(row.metric) + ' #' + row.record_id}</span><Badge value={row.origin} /><Badge value={row.status} /><span>{formatTime(row.occurred_at)}</span></li>;
      })}</ul> : <div className="empty">No recent records.</div> : <QueryState error={activity.error} />}
    </Panel>
  </>;
}

function Operations({ onLogout }: { onLogout: () => void }) {
  const [path, setPath] = useState(location.pathname);
  const [origin, setOrigin] = useState(() => sessionStorage.getItem('nexus-origin') || (isShowcase ? 'all' : 'live'));
  const [days, setDays] = useState(() => sessionStorage.getItem('nexus-days') || '30');
  const [refresh, setRefresh] = useState(0);
  const [error, setError] = useState('');
  const [meta, setMeta] = useState<ShowcaseMeta>();
  const [dark, setDark] = useState(() => {
    const stored = localStorage.getItem('nexus-theme');
    if (stored === 'dark' || stored === 'light') return stored === 'dark';
    return isShowcase;
  });
  const [route = '', record, nested] = path.split('/').filter(Boolean);
  const config = pages[route];
  const base = new URLSearchParams({ origin, days }).toString();
  const overview = path === '/';
  const monitor = route==='monitoring' && (!record || Boolean(monitoringSections[record]));
  const monitorTitle = monitor && record ? monitoringSections[record] : null;
  const title = overview ? 'Operations Command Center' : monitorTitle || config?.title || 'Workspace';
  const pageProps = { base, refresh, expire: onLogout, reload: () => setRefresh(value => value + 1) };
  const session = useQuery<{access: string}>('session', 0, onLogout);

  useEffect(() => {
    const handle = () => setPath(location.pathname);
    window.addEventListener('popstate', handle);
    return () => window.removeEventListener('popstate', handle);
  }, []);
  useEffect(() => { sessionStorage.setItem('nexus-origin', origin); sessionStorage.setItem('nexus-days', days); }, [origin, days]);
  useEffect(() => {
    document.documentElement.dataset.theme = dark ? 'dark' : 'light';
    localStorage.setItem('nexus-theme', dark ? 'dark' : 'light');
  }, [dark]);
  useEffect(() => {
    if (!isShowcase) return;
    loadShowcaseMeta().then(setMeta).catch(() => undefined);
  }, []);

  async function signOut() {
    if (isShowcase) {
      setError('Public showcase sessions are read-only. Sign-out is not required.');
      return;
    }
    try { await api('session', { method: 'DELETE' }); onLogout(); }
    catch (problem) {
      if (problem instanceof ApiError && problem.status === 401) onLogout();
      else setError(problem instanceof Error ? problem.message : 'Sign-out failed.');
    }
  }

  return <div className="shell">
    <aside className="sidebar"><Brand />
      <nav aria-label="Dashboard sections">{navigation.map(({ route: target, name, icon: Icon }) =>
        <AppLink key={target} to={'/' + target} className={route === target ? 'selected' : ''} current={route === target}><Icon size={18} />{name}</AppLink>)}</nav>
      <div className="sidebar-foot"><div><ShieldCheck size={16} /> {isShowcase ? 'Public read-only showcase' : session.data?.access === 'scoped_actions' ? 'Scoped action operator' : 'Read-only operator'}</div>
        {!isShowcase && <button onClick={signOut}><LogOut size={16} /> Sign out</button>}</div>
    </aside>
    <main className="workspace">
      <header className="topbar"><div aria-label="Breadcrumb"><LayoutDashboard size={15} /><AppLink to="/">Workspace</AppLink><ChevronRight size={14} />
        {monitorTitle ? <><AppLink to="/monitoring">System Monitoring</AppLink><ChevronRight size={14} />
          {nested ? <><AppLink to={'/monitoring/'+record}>{monitorTitle}</AppLink><ChevronRight size={14} /><strong>{nested}</strong></> : <strong>{monitorTitle}</strong>}</>
          : record && config ? <><AppLink to={'/' + route}>{config.title}</AppLink><ChevronRight size={14} /><strong>#{nested || record}</strong></>
          : <strong>{overview ? 'Overview' : title}</strong>}</div>
        <button className="icon-button" aria-label={dark ? 'Enable light theme' : 'Enable dark theme'} onClick={() => setDark(value => !value)}>{dark ? <Sun size={18} /> : <Moon size={18} />}</button></header>
      <div className="content">
        <ShowcaseBanner meta={meta} />
        <div className="page-heading"><div><h1>{title}</h1><p>{overview ? (isShowcase ? 'Interactive precomputed operations view built from verified NEXUS OPS workflows.' : 'Business activity and operating status across NEXUS OPS.') : config?.note}</p></div>
          <div className="filters"><label className="sr-only" htmlFor="origin">Record origin</label><select id="origin" value={origin} onChange={e => setOrigin(e.target.value)}>
            {['live', 'all', 'synthetic', 'historical', 'unattributed'].map(value => <option key={value} value={value}>{display(value)}</option>)}</select>
          <label className="sr-only" htmlFor="range">Date range</label><select id="range" value={days} onChange={e => setDays(e.target.value)}>
            <option value="7">Last 7 days</option><option value="30">Last 30 days</option><option value="90">Last 90 days</option><option value="0">All time</option>
          </select><button className="icon-button" aria-label="Refresh dashboard" onClick={pageProps.reload}><RefreshCw size={17} /></button></div></div>
        <div className="origin-note"><CircleHelp size={16} /><span>{isShowcase ? 'Filters apply to the precomputed showcase corpus. No live AI workflows run in this environment. '
          : record && (!monitor || nested) ? 'Record detail uses the record’s original provenance. '
          : monitor && record==='incidents' ? 'Incidents and thresholds apply to the entire environment. '
          : origin === 'live' ? 'Live origin contains controlled operational records captured under the closed live gate. '
          : origin === 'all' ? 'All origins include live, synthetic, historical, and unattributed records. '
          : 'Showing ' + display(origin).toLowerCase() + ' records. '}<span className="timezone">Times in Africa/Cairo.</span></span></div>
        {error && <div role="alert" className="message error">{error}</div>}
        {overview ? <OverviewPage {...pageProps} /> : monitor ? <Monitoring section={record || ''} trace={nested} {...pageProps} />
          : <BusinessPage path={path} {...pageProps} />}
        <footer><Database size={14} /> {isShowcase ? 'Precomputed reporting fixtures' : 'PostgreSQL reporting'} <span>{isShowcase ? 'Public showcase · no live stack' : 'Local workspace'}</span></footer>
      </div>
    </main>
  </div>;
}

function App() {
  const [signedIn, setSignedIn] = useState<boolean | undefined>(isShowcase ? true : undefined);
  const expire = useCallback(() => { if (!isShowcase) setSignedIn(false); }, []);
  useEffect(() => {
    if (isShowcase) return;
    api('session').then(() => setSignedIn(true)).catch(expire);
  }, [expire]);
  return signedIn === undefined ? <main className="login" role="status">Checking session…</main>
    : signedIn ? <Operations onLogout={expire} /> : <LoginScreen onLogin={() => setSignedIn(true)} />;
}

createRoot(document.getElementById('root')!).render(<App />);
