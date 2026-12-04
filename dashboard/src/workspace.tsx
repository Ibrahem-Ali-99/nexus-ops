import { useEffect, useState, type ReactNode } from 'react';
import { ArrowLeft, ChevronRight, Search } from 'lucide-react';
import { AppLink, Badge, HealthPanel, Pager, Panel, QueryState, display, formatTime, useQuery } from './ui';
import { ActionPanel } from './actions';

type Attributes = Record<string, string | number | boolean | null>;
type Row = { resource: string; record_id: number; title: string; occurred_at: string | null; origin: string; status: string; attributes: Attributes };
type TimelineEvent = { event_id: number; section: string; title: string; occurred_at: string | null; status: string; attributes: Attributes };
type Page<T> = { items: T[]; page: number; limit: number; has_next: boolean };
type Detail = { record: Row; sections: { section: string; count: number }[]; events: Page<TimelineEvent> };
type QueryProps = { base: string; refresh: number; expire: () => void; reload: () => void };

export const pages: Record<string, { title: string; resource: string; note: string }> = {
  inbox: { title: 'Email Inbox', resource: 'email', note: 'Incoming records, routing decisions and related work.' },
  finance: { title: 'Finance', resource: 'invoice', note: 'Invoice evidence, reconciliation and human approvals.' },
  sales: { title: 'Sales', resource: 'sale', note: 'Qualification, follow-up and synchronized CRM records.' },
  support: { title: 'Customer Support', resource: 'ticket', note: 'Ticket workload, conversation history and SLA deadlines.' },
  review: { title: 'Human Review', resource: 'review', note: 'Decisions, exceptions and drafts awaiting a human.' },
  monitoring: { title: 'System Monitoring', resource: 'crm', note: 'Service reachability, synchronization and delivery evidence.' },
  audit: { title: 'Audit Log', resource: 'audit', note: 'Searchable events linked to their business records.' },
};

export function recordPath(resource: string, id: number) {
  const primary: Record<string, string> = { email: 'inbox', invoice: 'finance', sale: 'sales', ticket: 'support', review: 'review', audit: 'audit' };
  if (primary[resource]) return '/' + primary[resource] + '/' + id;
  if (resource === 'approval') return '/review/approval/' + id;
  if (['crm', 'notification', 'error'].includes(resource)) return '/monitoring/' + resource + '/' + id;
  return undefined;
}

const attributesToResource: Record<string, string> = { email: 'email', invoice: 'invoice', inquiry: 'sale', ticket: 'ticket', approval: 'approval', crm_queue: 'crm' };
const statuses = new Set(['priority', 'approval_state', 'attachments', 'routing', 'validation', 'integrity', 'document_status', 'processing', 'lifecycle', 'sla_state', 'crm_state', 'eligibility', 'draft_state', 'mapping_state']);
const timestamps = new Set(['due_at','first_response_due','resolution_due','first_responded','resolved','closed','retry_at','sent_at','available_at','expires_at','responded_at']);
const words = (value: string) => /^[a-z][a-z_]+$/.test(value) ? display(value) : value;

function valueFor(key: string, attributes: Attributes): ReactNode {
  const value = attributes[key];
  if (value === null || value === undefined || value === '') return <span className="muted">—</span>;
  if (typeof value === 'number' && attributesToResource[key]) {
    const href = recordPath(attributesToResource[key], value);
    if (href) return <AppLink className="record-link" to={href}>#{value}</AppLink>;
  }
  if (key === 'related_id' && typeof value === 'number') {
    const href = recordPath(String(attributes.related_resource), value);
    if (href) return <AppLink className="record-link" to={href}>{display(String(attributes.related_resource))} #{value}</AppLink>;
  }
  if (statuses.has(key)) return <Badge value={String(value)} />;
  if (timestamps.has(key)) return formatTime(String(value));
  if (key === 'amount' || key === 'budget') return [attributes.currency, value].filter(Boolean).join(' ');
  return words(String(value));
}

function Properties({ values }: { values: Attributes }) {
  return <dl className="properties">{Object.entries(values).filter(([key, value]) => key !== 'related_resource' && value !== null).map(([key]) =>
    <div key={key} className={key === 'draft_preview' ? 'wide-field' : ''}><dt>{display(key)}</dt><dd>{valueFor(key, values)}</dd></div>)}</dl>;
}

function Age({ at }: { at: string | null }) {
  if (!at) return <>—</>;
  const minutes = Math.max(0, Math.floor((Date.now() - Date.parse(at)) / 60000));
  return <span title={formatTime(at)}>{minutes >= 1440 ? Math.floor(minutes / 1440) + 'd' : minutes >= 60 ? Math.floor(minutes / 60) + 'h' : minutes + 'm'}</span>;
}

const columns: Record<string, [string, string][]> = {
  email: [['classification','Classification'],['priority','Priority'],['attachments','Attachments']],
  invoice: [['supplier','Supplier'],['invoice_number','Invoice number'],['amount','Amount'],['approval_state','Approval']],
  sale: [['customer','Customer'],['organization','Organization'],['lead','Lead ID'],['budget','Declared budget'],['timeline','Timeline'],['crm_state','CRM']],
  ticket: [['customer','Customer'],['category','Category'],['priority','Priority'],['sla_state','SLA']],
  review: [['reason','Reason'],['related','Related record'],['age','Age']],
  crm: [['entity','Entity'],['attempts','Attempts'],['failure_code','Failure class'],['related','Related record']],
  notification: [['event','Event'],['attempts','Attempts'],['eligibility','Dispatch eligibility']],
  error: [['failure_code','Failure code'],['email','Email']],
  audit: [['section','Area'],['related_id','Related record']],
};

function Related({ attributes }: { attributes: Attributes }) {
  const links = Object.keys(attributesToResource).filter(key => typeof attributes[key] === 'number');
  return links.length ? <div className="inline-links">{links.map(key => <span key={key}>{display(key)} {valueFor(key, attributes)}</span>)}</div> : <>—</>;
}

function RecordsTable({ rows, resource }: { rows: Row[]; resource: string }) {
  const fields = columns[resource] || [];
  return <div className="scroll" tabIndex={0} role="region" aria-label="Record results"><table className="records">
    <thead><tr><th>Record</th>{fields.map(([key, name]) => <th key={key}>{name}</th>)}<th>State</th><th>Origin</th><th>Time</th></tr></thead>
    <tbody>{rows.map(row => { const path = recordPath(resource, row.record_id); return <tr key={row.record_id}>
      <td>{path ? <AppLink to={path} className="record-link">{words(row.title)}<ChevronRight size={13} /></AppLink> : words(row.title)}</td>
      {fields.map(([key]) => <td key={key}>{key === 'age' ? <Age at={row.occurred_at} /> : key === 'related' ? <Related attributes={row.attributes} /> : valueFor(key, row.attributes)}</td>)}
      <td><Badge value={row.status} /></td><td><Badge value={row.origin} /></td><td>{formatTime(row.occurred_at)}</td>
    </tr>; })}</tbody>
  </table></div>;
}

function OpportunitySummary({ base, refresh, expire }: QueryProps) {
  const result = useQuery<{items: {origin: string; currency: string; count: number; declared_budget: string}[]}>('opportunities?' + base, refresh, expire);
  return <Panel title="Qualified opportunities by currency" note="Declared budgets grouped by origin and currency. These amounts represent customer budgets.">
    {!result.data ? <QueryState error={result.error} /> : result.data.items.length ? <div className="budget-grid">
      {result.data.items.map(row => <div key={row.origin + row.currency}><Badge value={row.origin} /><strong>{row.currency} {row.declared_budget}</strong><span>{row.count} {row.count === 1 ? 'opportunity' : 'opportunities'}</span></div>)}
    </div> : <div className="empty">No qualified inquiries with explicit budgets in this selection.</div>}
  </Panel>;
}

function RecordDetail({ route, resource, id, refresh, expire, reload }: QueryProps & { route: string; resource: string; id: string }) {
  const [section, setSection] = useState('');
  const [page, setPage] = useState(1);
  const [actionMessage, setActionMessage] = useState('');
  const result = useQuery<Detail>('workspace/' + resource + '/' + id + '?' + new URLSearchParams({ section, page: String(page) }), refresh, expire);
  if (!result.data) return <Panel title="Record details"><QueryState error={result.error} retry={reload} /></Panel>;
  const { record, sections, events } = result.data;
  const actionResource = resource === 'review' && record.attributes.review_key ? 'human_review'
    : resource === 'error' && record.record_id < 1000000000000 ? 'routing'
      : ['approval','ticket','crm','notification'].includes(resource) ? resource : null;
  return <div className="route-stack">
    <AppLink className="record-link" to={'/' + route}><ArrowLeft size={16} /> Back to {pages[route].title}</AppLink>
    <Panel title={words(record.title)} note={formatTime(record.occurred_at)} extra={<div className="badge-stack"><Badge value={record.origin} /><Badge value={record.status} /></div>}>
      {resource === 'invoice' && <p className="context-note">Amounts are specific to this invoice and its currency.</p>}
      <Properties values={record.attributes} />
      {resource === 'email' && <AppLink className="record-link panel-link" to={'/monitoring/traces/email:' + id}>Open correlated business trace</AppLink>}
    </Panel>
    {actionMessage && <div role="status" className="origin-note">{actionMessage}</div>}
    {actionResource && <ActionPanel resource={actionResource} id={Number(record.attributes.review_key || id)} refresh={refresh}
      expire={expire} onComplete={message => { setActionMessage(message); reload(); }} />}
    {sections.length > 0 && <Panel title="Record evidence" note="Sanitized timeline and related records">
      <div className="segments" aria-label="Evidence sections">
        {[{section: '', count: sections.reduce((sum, entry) => sum + entry.count, 0)}, ...sections].map(entry =>
          <button type="button" key={entry.section} aria-pressed={section === entry.section} onClick={() => { setSection(entry.section); setPage(1); }}>{entry.section ? display(entry.section) : 'All evidence'} <span>{entry.count}</span></button>)}
      </div>
      {section === 'line_items' ? <div className="scroll" tabIndex={0} role="region" aria-label="Extracted invoice lines"><table><thead><tr><th>Line</th><th>Item</th><th>Quantity</th><th>Unit price</th><th>Line total</th><th>Currency</th></tr></thead>
        <tbody>{events.items.map(event => <tr key={event.event_id}>{['line','item','quantity','unit_price','line_total','currency'].map(key => <td key={key}>{valueFor(key,event.attributes)}</td>)}</tr>)}</tbody></table></div>
        : <ol className="timeline">{events.items.map(event => <li key={event.event_id}>
          <div className="timeline-heading"><div><strong>{words(event.title)}</strong><small>{display(event.section)} · {formatTime(event.occurred_at)}</small></div><Badge value={event.status} /></div>
          <Properties values={event.attributes} />
        </li>)}</ol>}
      {!events.items.length && <div className="empty">No evidence on this page.</div>}
      {(page > 1 || events.has_next) && <Pager page={page} hasNext={events.has_next} change={setPage} />}
    </Panel>}
  </div>;
}

export function BusinessPage({ path, ...query }: QueryProps & { path: string }) {
  const [route, second, third] = path.split('/').filter(Boolean);
  const config = pages[route];
  if (!config) return <Panel title="Page unavailable"><AppLink to="/">Back to Overview</AppLink></Panel>;
  if (second) return <RecordDetail key={path} route={route} resource={third ? second : config.resource} id={third || second} {...query} />;
  return <RecordList key={route + query.base} route={route} {...query} />;
}

function RecordList({ route, base, refresh, expire, reload }: QueryProps & { route: string }) {
  const config = pages[route];
  const [resource, setResource] = useState(config.resource);
  const [input, setInput] = useState('');
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);
  useEffect(() => {
    const timer = window.setTimeout(() => { setSearch(input.trim()); setPage(1); }, 220);
    return () => window.clearTimeout(timer);
  }, [input]);
  const query = base + '&' + new URLSearchParams({ page: String(page), search });
  const result = useQuery<Page<Row>>('workspace/' + resource + '?' + query, refresh, expire);
  return <div className="route-stack">
    {route === 'sales' && <OpportunitySummary {...{base, refresh, expire, reload}} />}
    {route === 'monitoring' && <HealthPanel refresh={refresh} expire={expire} />}
    <Panel title={route === 'monitoring' ? 'Processing records' : config.title} note={
      route === 'inbox' ? 'Search by internal reference, classification or state. Message contents stay private.'
        : route === 'audit' ? 'Search event names, outcomes, areas or related internal references.'
        : route === 'monitoring' ? 'Check the origin column to distinguish operational records from synthetic validation records.'
        : undefined}>
      <div className="list-toolbar">
        {route === 'monitoring' && <div className="segments" aria-label="Monitoring record types">{[['crm','CRM queue'],['notification','Notifications'],['error','Processing errors']].map(([key,name]) =>
          <button key={key} onClick={() => { setResource(key); setPage(1); }} aria-pressed={resource === key}>{name}</button>)}</div>}
        <label className="searchbox"><Search size={17} /><span className="sr-only">Search records</span><input value={input} maxLength={120} placeholder="Search records" onChange={event => setInput(event.target.value)} /></label>
      </div>
      {!result.data ? <QueryState error={result.error} retry={reload} /> : result.data.items.length
        ? <RecordsTable rows={result.data.items} resource={resource} />
        : <div className="empty">No records match these filters.</div>}
      {(page > 1 || result.data?.has_next) && <Pager page={page} hasNext={result.data?.has_next} change={setPage} />}
    </Panel>
  </div>;
}
