import { useEffect, useState, type MouseEvent, type ReactNode } from "react";
import { ChevronLeft, ChevronRight, Server } from "lucide-react";
import { isShowcase, showcaseApi, ShowcaseError } from './showcase';

type Service = { name: string; status: string };

const labels: Record<string, string> = {
  email: 'Incoming email', classification: 'Classification', routing: 'Business routing',
  sales: 'Sales inquiry', invoices: 'Invoice', approvals: 'Approval', support: 'Support ticket',
  crm: 'CRM synchronization', notifications: 'Notification', live: 'Live', synthetic: 'Synthetic',
  historical: 'Historical', unattributed: 'Unattributed', all: 'All origins',
  not_probed: 'Not probed', reachable: 'Reachable',
};
export const display = (value: string) => labels[value] ?? (value.charAt(0).toUpperCase() + value.slice(1)).replaceAll('_', ' ');
export const countFormat = new Intl.NumberFormat('en');
const cairo = new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' });
export const formatTime = (value: string | null) => value ? cairo.format(new Date(value)) : '—';

export class ApiError extends Error {
  constructor(public status: number, message: string, public outcome?: string) { super(message); }
}

export async function api<T>(path: string, init?: RequestInit): Promise<T> {
  if (isShowcase) {
    try {
      return await showcaseApi<T>(path, init);
    } catch (problem) {
      if (problem instanceof ShowcaseError) throw new ApiError(problem.status, problem.message, problem.outcome);
      throw problem;
    }
  }
  const response = await fetch('/api/' + path, { ...init, cache: 'no-store' });
  if (!response.ok) {
    const body = await response.json().catch(() => ({}));
    throw new ApiError(response.status, body.detail || 'The dashboard could not complete the request.', body.outcome);
  }
  if (response.status === 204) return undefined as T;
  return response.json() as Promise<T>;
}

export function statusTone(value: string) {
  return ['critical', 'overdue', 'failed', 'retryable_failure', 'conflict', 'unavailable', 'dead', 'breach', 'exhausted', 'missed'].includes(value) ? 'danger'
    : ['pending', 'review', 'review_required', 'in_progress', 'unattributed', 'deferred', 'held_gate', 'blocked', 'degraded', 'stale', 'abandoned', 'ambiguous'].includes(value) ? 'warning'
      : ['healthy', 'succeeded', 'sent', 'qualified', 'accepted', 'live', 'resolved', 'matched', 'eligible', 'active', 'completed', 'met', 'recovered', 'current'].includes(value) ? 'good'
        : ['synthetic', 'open', 'reachable'].includes(value) ? 'accent' : 'neutral';
}

export function Badge({ value }: { value: string }) {
  return <span className={'badge ' + statusTone(value)}><i />{display(value)}</span>;
}

export function Panel({ title, note, children, extra, className = '' }: { title: string; note?: string; children: ReactNode; extra?: ReactNode; className?: string }) {
  return <section className={'panel ' + className}><div className="panel-heading"><div><h2>{title}</h2>{note && <p>{note}</p>}</div>{extra}</div>{children}</section>;
}



export function AppLink({ to, children, className, current }: { to: string; children: ReactNode; className?: string; current?: boolean }) {
  function open(event: MouseEvent<HTMLAnchorElement>) {
    if (event.button || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    if (location.pathname !== to) {
      history.pushState({}, '', to);
      window.dispatchEvent(new PopStateEvent('popstate'));
      window.scrollTo(0, 0);
    }
  }
  return <a href={to} onClick={open} className={className} aria-current={current ? 'page' : undefined}>{children}</a>;
}

export function useQuery<T>(url: string | null, version: number, expire: () => void) {
  const [result, setResult] = useState<{ key: string; data?: T; error?: string }>({ key: '' });
  const key = url + ':' + version;
  useEffect(() => {
    if (!url) return;
    const control = new AbortController();
    api<T>(url, { signal: control.signal }).then(data => setResult({ key, data })).catch(problem => {
      if (control.signal.aborted) return;
      if (problem instanceof ApiError && problem.status === 401) expire();
      else setResult({ key, error: problem instanceof Error ? problem.message : 'The report could not load.' });
    });
    return () => control.abort();
  }, [url, key, expire]);
  return result.key === key ? result : { key };
}

export function QueryState({ error, retry }: { error?: string; retry?: () => void }) {
  return error ? <div className="message error" role="alert">{error}{retry && <button onClick={retry}>Try again</button>}</div>
    : <div className="empty" role="status">Loading report…</div>;
}

export function Pager({ page, hasNext, change }: { page: number; hasNext?: boolean; change: (page: number) => void }) {
  return <div className="pagination"><span>Page {page}</span>
    <button className="icon-button" aria-label="Previous page" disabled={page <= 1} onClick={() => change(page - 1)}><ChevronLeft size={17} /></button>
    <button className="icon-button" aria-label="Next page" disabled={!hasNext} onClick={() => change(page + 1)}><ChevronRight size={17} /></button>
  </div>;
}

export function HealthPanel({ refresh, expire }: { refresh: number; expire: () => void }) {
  const result = useQuery<{services: Service[]}>('health', refresh, expire);
  return <Panel title="Infrastructure reachability" note="Local probes · isolated services are marked unprobed" extra={<Server size={19} />}>
    {result.data ? <ul className="services">{result.data.services.map(service => <li key={service.name}>{service.name}<Badge value={service.status} /></li>)}</ul>
      : <QueryState error={result.error} />}
  </Panel>;
}
