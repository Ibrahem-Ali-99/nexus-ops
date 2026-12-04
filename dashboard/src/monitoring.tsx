import { useState, type FormEvent, type ReactNode } from 'react';
import { Activity, AlertTriangle, BarChart3, ListTree, Radar, ShieldCheck, Workflow } from 'lucide-react';
import { AppLink, Badge, Panel, Pager, QueryState, countFormat, display, formatTime, useQuery } from './ui';
import { BusinessPage, recordPath } from './workspace';

export const monitoringSections: Record<string,string> = {
  performance: 'Performance', failures: 'Failure investigation', traces: 'Business traces',
  executions: 'Native executions', incidents: 'Incidents', records: 'Queue records',
};
type Props = { base: string; refresh: number; expire: () => void; reload: () => void };
type Page<T> = { items: T[]; has_next: boolean };
type Outcome = { metric: string; status: string; count: number };
type Latency = { metric: string; samples: number; median_ms: number | null; p95_ms: number | null; p99_ms: number | null };
type Retry = { stage: string; total: number; retried: number; completed: number; failed: number };
type Summary = {
  observed_at: string; outcomes: Outcome[]; latency: Latency[]; retries: Retry[];
  throughput: { day: string; metric: string; count: number }[];
  sla: { milestone: string; status: string; count: number }[];
};
type Queue = { queue: string; eligibility: string; count: number; oldest_age_seconds: number; expired_leases: number; exhausted: number };
type Service = { name: string; status: string; checked_at: string | null; last_success_at: string | null };
type Snapshot = { status: string; checked_at: string | null; workflows: { id: string; name: string; state: string }[] };
type Trace = { trace: string; occurred_at: string; origin: string; association: string };
type Event = {
  trace: string; event_key: string; occurred_at: string | null; origin: string; stage: string; state: string;
  resource: string; record_id: number | null; attempt: number | null; error_category: string | null;
  execution_id: number | null; audit: boolean; eligibility?: string;
};
type Execution = {
  execution_id: number; workflow: string; state: string; mode: string; occurred_at: string;
  started_at: string | null; stopped_at: string | null; origin: string; trace: string | null;
  retry_of: string | null; recovered_by: string | null;
};
type Incident = { incident_id: number; signal: string; opened_at: string; recovered_at: string | null; status: string; opened_execution: number; recovered_execution: number | null };
type Threshold = {
  signal: string; threshold: number; window_minutes: number; consecutive: number; checked_at: string | null;
  value: number | null; enabled: boolean; freshness: string;
};
const latencyNames: Record<string, string> = {
  intake_to_first_pass_routing: 'Persisted intake to successful first-pass routing',
  gmail_evidence_to_first_pass_document: 'First Gmail evidence to first-pass document validation',
  intake_to_first_pass_delivery: 'Persisted intake to first-pass notification delivery',
  receipt_to_delivery_elapsed: 'Provider receipt to durable notification delivery',
  routing_active: 'Routing claim to completion', classification_queue: 'Intake to first classification claim',
  classification_inference: 'Classification inference', sales_inference: 'Sales inference',
  support_inference: 'Support inference', invoice_extraction: 'Invoice extraction',
  crm_attempt: 'CRM attempt', crm_queue: 'CRM enqueue to first claim',
  notification_queue: 'Notification enqueue to first claim', notification_delivery: 'Notification claim to delivery',
  scoped_recovery: 'Scoped recovery run',
};
const percent = (n: number, total: number) => total ? (100 * n / total).toFixed(1) + '%' : '—';
const latency = (n: number | null) => n === null ? '—' : n < 1_000 ? n.toLocaleString() + ' ms'
  : n < 60_000 ? (n / 1_000).toFixed(2) + ' s' : (n / 60_000).toFixed(1) + ' min';
const tracePath = (trace: string) => '/monitoring/traces/' + trace;

function DataTable({ columns, label, children }: { columns: string[]; label: string; children: ReactNode }) {
  return <>
    {columns.length>3 && <p className="monitor-scroll-hint">Scroll horizontally to see all columns.</p>}
    <div className="scroll" tabIndex={0} role="region" aria-label={label}>
      <table className="records monitoring-table"><thead><tr>{columns.map(column => <th scope="col" key={column}>{column}</th>)}</tr></thead>
        <tbody>{children}</tbody></table>
    </div>
  </>;
}

function Reference({ resource, id }: { resource: string; id: number | null }) {
  const link = id && recordPath(resource, id);
  return link ? <AppLink to={link} className="record-link">{display(resource)} #{id}</AppLink>
    : id ? <>{display(resource)} #{id}</> : <span className="muted">Unlinked</span>;
}

function EventReference({ row }: { row: Event }) {
  if (row.stage==='routing' && (row.state==='abandoned' || row.state==='completed') && row.trace.startsWith('email:')) {
    return <Reference resource="email" id={Number(row.trace.slice(6))} />;
  }
  return <Reference resource={row.resource} id={row.record_id} />;
}

function HealthView({ base, refresh, expire, reload }: Props) {
  const health = useQuery<{services: Service[]}>('health', refresh, expire);
  const queues = useQuery<{items: Queue[]}>('monitoring/queues?' + base, refresh, expire);
  const workflow = useQuery<Snapshot>('monitoring/workflows', refresh, expire);
  const candidates = queues.data?.items.filter(row => ['candidate','eligible'].includes(row.eligibility)).reduce((s,row) => s + row.count,0);
  const held = queues.data?.items.filter(row => ['held_gate','held_historical','isolated_synthetic','isolated','unattributed'].includes(row.eligibility))
    .reduce((s,row) => s + row.count,0);
  return <>
    <div className="grid overview-summary">
      <Panel title="Service reachability" note="Local probes. Last success is retained for this API process." extra={<Radar size={18} />}>
        {health.data ? <DataTable columns={['Service','State','Last successful check']} label="Service reachability">
          {health.data.services.map(row => <tr key={row.name}><td>{row.name}</td><td><Badge value={row.status} /></td><td>{formatTime(row.last_success_at)}</td></tr>)}
        </DataTable> : <QueryState error={health.error} retry={reload} />}
        {health.data && <p className="monitor-note">Last checked {formatTime(health.data.services[0]?.checked_at ?? null)}. EspoCRM uses an unauthenticated reachability probe.</p>}
      </Panel>
      <Panel title="Queue pressure" note="Current state of records in the selected date and origin." extra={<Activity size={18} />}>
        {queues.data ? <>
          <div className="quick-stats"><div><strong>{candidates}</strong><span>Eligible or candidate</span></div><div><strong>{held}</strong><span>Held or isolated</span></div>
            <div><strong>{queues.data.items.reduce((s,row) => s + row.expired_leases, 0)}</strong><span>Expired leases</span></div></div>
          <AppLink className="record-link panel-link" to="/monitoring/records">Inspect queue records</AppLink>
        </> : <QueryState error={queues.error} retry={reload} />}
      </Panel>
    </div>
    <Panel title="Backlog by eligibility" note="Candidates can still require an eligible worker, policy or explicit record grant.">
      {!queues.data ? <QueryState error={queues.error} retry={reload} /> : queues.data.items.length
        ? <DataTable columns={['Queue','Eligibility','Records','Oldest','Expired leases','Exhausted']} label="Backlog by eligibility">
          {queues.data.items.map(row => <tr key={row.queue + row.eligibility}><td>{display(row.queue)}</td><td><Badge value={row.eligibility} /></td>
            <td>{countFormat.format(row.count)}</td><td>{latency(row.oldest_age_seconds * 1_000)}</td><td>{row.expired_leases}</td><td>{row.exhausted}</td></tr>)}
        </DataTable> : <div className="empty">No backlog in this selection.</div>}
    </Panel>
    <Panel title="Workflow activation" note="Read from the supported n8n CLI snapshot. A stale snapshot shows the last observed state."
      extra={workflow.data && <Badge value={workflow.data.status} />}>
      {!workflow.data ? <QueryState error={workflow.error} retry={reload} /> : workflow.data.workflows.length
        ? <><p className="monitor-note">Observed {formatTime(workflow.data.checked_at)}</p>
          <ul className="workflow-states">{workflow.data.workflows.map(row => <li key={row.id}><span>{row.name}</span><Badge value={row.state} /></li>)}</ul></>
        : <div className="empty">A workflow activation check has not been recorded.</div>}
    </Panel>
  </>;
}

function OutcomeRow({ label, count, denominator }: { label: string; count: number; denominator: number }) {
  return <li><div><span>{label}</span><strong>{countFormat.format(count)} / {countFormat.format(denominator)} · {percent(count,denominator)}</strong></div>
    {denominator > 0 && <progress max={denominator} value={count} aria-label={label} />}</li>;
}

function Performance({ base, refresh, expire, reload }: Props) {
  const result = useQuery<Summary>('monitoring/summary?' + base, refresh, expire);
  if (!result.data) return <Panel title="Measured performance"><QueryState error={result.error} retry={reload} /></Panel>;
  const { observed_at, outcomes, latency: timings, retries, throughput, sla } = result.data;
  const tally = (metric: string, ...states: string[]) => outcomes.filter(o => o.metric===metric && (!states.length || states.includes(o.status))).reduce((n,o) => n+o.count,0);
  const routed = tally('routing','automated','human_review'), matched = tally('invoices','matched'), reconciled = tally('invoices')-tally('invoices','not_reconciled');
  const crmDone = tally('crm','succeeded'), crmDecided = tally('crm','succeeded','review','retryable_failure');
  const daily = [...new Set(throughput.map(row => row.day))].sort().reverse().slice(0,14);
  const totalFor = (metric: string, day: string) => throughput.find(row => row.metric===metric && row.day===day)?.count ?? 0;
  const priorities = outcomes.filter(row => row.metric==='support_priority');
  return <>
    <div className="freshness"><Activity size={15} /> Observed {formatTime(observed_at)} Cairo time</div>
    <div className="grid overview-summary">
      <Panel title="Throughput" note="Email receipts and recorded routing outcomes by Cairo date. Latest 14 dates with activity.">
        {daily.length ? <DataTable columns={['Date','Email receipts','Routing outcomes']} label="Daily throughput">
          {daily.map(day => <tr key={day}><td>{day}</td><td>{countFormat.format(totalFor('email',day))}</td><td>{countFormat.format(totalFor('routing',day))}</td></tr>)}
        </DataTable> : <div className="empty">No throughput data in this selection.</div>}
      </Panel>
      <Panel title="Operational effectiveness" note="These ratios describe recorded outcomes in the selected cohort.">
        <ul className="outcome-bars">
          <OutcomeRow label="Automated routing" count={tally('routing','automated')} denominator={routed} />
          <OutcomeRow label="Human review" count={tally('routing','human_review')} denominator={routed} />
          <OutcomeRow label="Invoice matches" count={matched} denominator={reconciled} />
          <OutcomeRow label="Invoice exceptions" count={reconciled-matched} denominator={reconciled} />
          <OutcomeRow label="Sales qualification" count={tally('sales','qualified')} denominator={tally('sales')} />
          <OutcomeRow label="CRM queue success" count={crmDone} denominator={crmDecided} />
        </ul>
        <p className="monitor-note">{countFormat.format(tally('duplicate_prevention'))} recorded duplicate-prevention events.</p>
      </Panel>
    </div>
    <Panel title="Latency by measurement boundary" note="Median needs 3 samples, p95 needs 20 and p99 needs 100. A dash indicates insufficient evidence.">
      {timings.length ? <DataTable columns={['Measurement','Samples','Median','p95','p99']} label="Latency percentiles">
        {timings.map(row => <tr key={row.metric}><td>{latencyNames[row.metric] || display(row.metric)}</td><td>{countFormat.format(row.samples)}</td>
          <td>{latency(row.median_ms)}</td><td>{latency(row.p95_ms)}</td><td>{latency(row.p99_ms)}</td></tr>)}
      </DataTable> : <div className="empty">No latency measurements in this selection.</div>}
      <p className="monitor-note">First-pass intervals cover persisted boundaries. Recovery measures the separate authorized worker run.</p>
    </Panel>
    <Panel title="Stage reliability" note="Success and failure rates use completed and failed observations. Retry frequency uses all attempts represented in the table.">
      {retries.length ? <DataTable columns={['Stage','Observed','Completed','Failed','Retried']} label="Stage reliability">
        {retries.map(row => <tr key={row.stage}><td>{display(row.stage)}</td><td>{countFormat.format(row.total)}</td>
          <td>{row.completed} · {percent(row.completed,row.completed+row.failed)}</td><td>{row.failed} · {percent(row.failed,row.completed+row.failed)}</td>
          <td>{row.retried} · {percent(row.retried,row.total)}</td></tr>)}
      </DataTable> : <div className="empty">No stage attempts in this selection.</div>}
    </Panel>
    <div className="grid overview-summary">
      <Panel title="Support priorities">
        {priorities.length ? <ul className="outcome-bars">{priorities.map(row => <OutcomeRow key={row.status}
          label={display(row.status)} count={row.count} denominator={tally('support_priority')} />)}</ul>
          : <div className="empty">No support tickets in this selection.</div>}
      </Panel>
      <Panel title="SLA deadline compliance" note="Compliance counts met and missed milestones. Future deadlines and closed cycles without a deadline outcome are shown separately.">
        {sla.length ? <DataTable columns={['Milestone','Outcome','Count']} label="SLA deadline compliance">
          {sla.map(row => <tr key={row.milestone + row.status}><td>{display(row.milestone)}</td><td><Badge value={row.status} /></td>
            <td>{row.count}{row.status==='met' && ' · '+percent(row.count,sla.filter(s => s.milestone===row.milestone && ['met','missed'].includes(s.status)).reduce((n,s)=>n+s.count,0))}</td></tr>)}
        </DataTable> : <div className="empty">No SLA deadline evidence in this selection.</div>}
      </Panel>
    </div>
  </>;
}

function FilterBar({ search, stage, onSearch, onStage }: { search: string; stage?: string; onSearch: (s: string) => void; onStage?: (v: string) => void }) {
  const [input,setInput] = useState(search);
  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    onSearch(input.trim());
  }
  return <form onSubmit={submit} className="list-toolbar monitoring-filters">
    <label className="searchbox"><span className="sr-only">Correlation reference</span>
      <input value={input} onChange={e => setInput(e.target.value)} placeholder="Filter by reference" maxLength={80} pattern="[A-Za-z0-9_.:\-]*" />
    </label>
    <button type="submit">Search</button>
    {onStage && <label className="monitor-label">Stage <select value={stage} onChange={e=>onStage(e.target.value)}>{[
      '', 'email_intake','gmail_attachment','classification','routing','document_processing','crm','notification','recovery',
    ].map(key => <option key={key} value={key}>{key ? display(key) : 'All stages'}</option>)}</select></label>}
  </form>;
}

function Traces({ base, refresh, expire, reload }: Props) {
  const [page,setPage] = useState(1), [search,setSearch] = useState('');
  const result = useQuery<Page<Trace>>('monitoring/traces?' + base + '&' + new URLSearchParams({page:String(page),search}),refresh,expire);
  return <Panel title="Correlated business traces" note="References are internal. Unlinked and ambiguous evidence stays visible.">
    <FilterBar search={search} onSearch={value=>{setSearch(value);setPage(1);}} />
    {!result.data ? <QueryState error={result.error} retry={reload} /> : result.data.items.length
      ? <DataTable columns={['Reference','Origin','First observed','Association']} label="Correlated business traces">
        {result.data.items.map(row => <tr key={row.trace}><td><AppLink to={tracePath(row.trace)} className="record-link">{row.trace}</AppLink></td>
          <td><Badge value={row.origin} /></td><td>{formatTime(row.occurred_at)}</td><td><Badge value={row.association} /></td></tr>)}
      </DataTable> : <div className="empty">No traces match these filters.</div>}
    {(page>1 || result.data?.has_next) && <Pager page={page} hasNext={result.data?.has_next} change={setPage} />}
  </Panel>;
}

function TraceDetail({ trace, refresh, expire, reload }: Props & { trace: string }) {
  const [page,setPage] = useState(1);
  const result = useQuery<{trace: Trace; events: Page<Event>; links: {resource: string; record_id: number}[]}>(
    'monitoring/traces/' + encodeURIComponent(trace) + '?page=' + page,refresh,expire);
  return <Panel title={'Trace ' + trace} note="Persisted attempt history, linked records and sanitized audit evidence.">
    {!result.data ? <QueryState error={result.error} retry={reload} /> : <>
      <div className="trace-summary"><Badge value={result.data.trace.origin} /><Badge value={result.data.trace.association} />
        <span>{formatTime(result.data.trace.occurred_at)}</span></div>
      {result.data.links.length > 0 && <div className="inline-links monitor-links">{result.data.links.map(row =>
        <Reference key={row.resource+row.record_id} resource={row.resource} id={row.record_id} />)}</div>}
      {result.data.events.items.length ? <ol className="timeline monitor-timeline">{result.data.events.items.map(row => <li key={row.event_key}>
        <div className="timeline-heading"><div><strong>{display(row.stage)}</strong>
          <small>{formatTime(row.occurred_at)}{row.audit && ' · Audit evidence'}{!!row.attempt && ' · Attempt '+row.attempt}
            {!!row.execution_id && ' · n8n #'+row.execution_id}</small></div><Badge value={row.state} /></div>
        <div className="trace-summary"><EventReference row={row} />
          {row.error_category && <span className="muted">{display(row.error_category)}</span>}</div>
      </li>)}</ol> : <div className="empty">This reference has no surviving timeline events.</div>}
    </>}
    {(page>1 || result.data?.events.has_next) && <Pager page={page} hasNext={result.data?.events.has_next} change={setPage} />}
  </Panel>;
}

function Failures({ base, refresh, expire, reload }: Props) {
  const [page,setPage] = useState(1), [search,setSearch] = useState(''), [stage,setStage] = useState('');
  const result = useQuery<Page<Event>>('monitoring/failures?' + base + '&' + new URLSearchParams({page:String(page),search,stage}),refresh,expire);
  return <Panel title="Failed and abandoned stages" note="Open the correlation reference for attempt history and audit evidence. Eligible actions appear on the linked record for authorized operators.">
    <FilterBar search={search} stage={stage} onSearch={value=>{setSearch(value);setPage(1);}} onStage={value=>{setStage(value);setPage(1);}} />
    {!result.data ? <QueryState error={result.error} retry={reload} /> : result.data.items.length
      ? <DataTable columns={['Correlation','Stage / error','Affected record','Origin / state','Recovery eligibility']} label="Failure investigation">
        {result.data.items.map(row => <tr key={row.trace+row.event_key}><td><AppLink className="record-link" to={tracePath(row.trace)}>{row.trace}</AppLink>
          <small>{formatTime(row.occurred_at)}{!!row.attempt && ' · Attempt '+row.attempt}</small></td>
          <td>{display(row.stage)}<small>{row.error_category ? display(row.error_category) : 'Uncategorized'}</small></td>
          <td><EventReference row={row} /></td><td><div className="badge-stack"><Badge value={row.origin} /><Badge value={row.state} /></div></td>
          <td>{row.eligibility && <Badge value={row.eligibility} />}</td></tr>)}
      </DataTable> : <div className="empty">No failed or abandoned events match these filters.</div>}
    {(page>1 || result.data?.has_next) && <Pager page={page} hasNext={result.data?.has_next} change={setPage} />}
  </Panel>;
}

function Executions({ base, refresh, expire, reload }: Props) {
  const [page,setPage] = useState(1), [state,setState] = useState('');
  const result = useQuery<Page<Execution>>('monitoring/executions?' + base + '&' + new URLSearchParams({page:String(page),state}),refresh,expire);
  return <Panel title="Native n8n executions" note="Metadata only. Select All origins to include native executions without a durable business association.">
    <label className="monitor-label">Execution state <select value={state} onChange={e=>{setState(e.target.value);setPage(1);}}>
      {['','completed','running','waiting','new','failed','abandoned','retried'].map(value => <option key={value} value={value}>{value ? display(value) : 'All states'}</option>)}
    </select></label>
    {!result.data ? <QueryState error={result.error} retry={reload} /> : result.data.items.length
      ? <DataTable columns={['Execution','Workflow','State','Started / duration','Business trace']} label="Native n8n executions">
        {result.data.items.map(row => <tr key={row.execution_id}><td>#{row.execution_id}<small>{display(row.mode)}</small></td>
          <td>{row.workflow.replace(/^NEXUS OPS \| /,'')}</td><td><Badge value={row.state} />
            {row.retry_of && <small>Retry of #{row.retry_of}</small>}{row.recovered_by && <small>Recovered by #{row.recovered_by}</small>}</td>
          <td>{formatTime(row.started_at || row.occurred_at)}<small>{row.started_at && row.stopped_at ? latency(Date.parse(row.stopped_at)-Date.parse(row.started_at)) : '—'}</small></td>
          <td>{row.trace ? <AppLink className="record-link" to={tracePath(row.trace)}>{row.trace}</AppLink> : <Badge value={row.origin} />}</td></tr>)}
      </DataTable> : <div className="empty">No native executions match these filters.</div>}
    {(page>1 || result.data?.has_next) && <Pager page={page} hasNext={result.data?.has_next} change={setPage} />}
  </Panel>;
}

function Incidents({ refresh, expire, reload }: Props) {
  const [page,setPage] = useState(1);
  const result = useQuery<{incidents: Page<Incident>; thresholds: Threshold[]; external_delivery: string}>('monitoring/incidents?page='+page,refresh,expire);
  if (!result.data) return <Panel title="Monitoring incidents"><QueryState error={result.error} retry={reload} /></Panel>;
  return <>
    <Panel title="Monitoring incidents" note="Environment-wide internal observations. External alert delivery is disabled." extra={<ShieldCheck size={18} />}>
      {result.data.incidents.items.length ? <DataTable columns={['Incident','Signal','State','Opened / execution','Recovered / execution']} label="Monitoring incidents">
        {result.data.incidents.items.map(row => <tr key={row.incident_id}><td>#{row.incident_id}</td><td>{display(row.signal)}</td>
          <td><Badge value={row.status} /></td><td>{formatTime(row.opened_at)}<small>n8n #{row.opened_execution}</small></td>
          <td>{formatTime(row.recovered_at)}{row.recovered_execution && <small>n8n #{row.recovered_execution}</small>}</td></tr>)}
      </DataTable> : <div className="empty">No monitoring incidents have been recorded.</div>}
      {(page>1 || result.data.incidents.has_next) && <Pager page={page} hasNext={result.data.incidents.has_next} change={setPage} />}
    </Panel>
    <Panel title="Thresholds and sample freshness" note="Configurable monitoring policy. Samples are recorded by the internal monitoring workflow.">
      <DataTable columns={['Signal','Threshold','Window','Consecutive samples','Last sample','State']} label="Monitoring thresholds">
        {result.data.thresholds.map(row => <tr key={row.signal}><td>{display(row.signal)}</td><td>{row.threshold}</td><td>{row.window_minutes} min</td>
          <td>{row.consecutive}</td><td>{formatTime(row.checked_at)}{row.value!==null && <small>Value {row.value}</small>}</td>
          <td><Badge value={row.enabled ? row.freshness : 'disabled'} /></td></tr>)}
      </DataTable>
    </Panel>
  </>;
}

export function Monitoring({ section, trace, ...props }: Props & { section: string; trace?: string }) {
  const sections = [
    ['', 'Health', Radar], ['performance', monitoringSections.performance, BarChart3],
    ['failures', 'Failures', AlertTriangle], ['traces', 'Traces', ListTree],
    ['executions', 'Executions', Workflow], ['incidents', 'Incidents', ShieldCheck], ['records', 'Records', Activity],
  ] as const;
  return <div className="route-stack">
    <nav className="monitor-nav" aria-label="Monitoring views">{sections.map(([key,label,Icon]) => <AppLink key={key}
      to={'/monitoring' + (key ? '/'+key : '')} className={section===key ? 'selected' : ''} current={section===key}><Icon size={16} />{label}</AppLink>)}</nav>
    {section==='performance' ? <Performance {...props} /> : section==='failures' ? <Failures key={props.base} {...props} />
      : section==='traces' ? trace ? <TraceDetail key={trace} trace={trace} {...props} /> : <Traces key={props.base} {...props} />
      : section==='executions' ? <Executions key={props.base} {...props} /> : section==='incidents' ? <Incidents {...props} />
      : section==='records' ? <BusinessPage path="/monitoring" {...props} /> : <HealthView {...props} />}
  </div>;
}
