import { useRef, useState, type FormEvent } from 'react';
import { ApiError, Badge, Panel, QueryState, api, display, formatTime, useQuery } from './ui';
import { isShowcase } from './showcase';

type AuditEvent = { event_id: number; actor: string; action: string; outcome: string; occurred_at: string; recovery_status?: string };
type Capabilities = { enabled: boolean; actions: string[]; history: AuditEvent[]; version?: string; csrf?: string };

const labels: Record<string, string> = {
  approve: 'Approve internal follow-up', reject: 'Reject request', review: 'Request further review',
  acknowledge_review: 'Acknowledge review', resolve_review: 'Resolve review',
  start: 'Mark in progress', acknowledge: 'Record first response', resolve: 'Resolve ticket',
  close: 'Close ticket', reopen: 'Reopen ticket', request_retry: 'Request targeted recovery',
};
const explanations: Record<string, string> = {
  approve: 'Record approval for internal follow-up.',
  reject: 'Record a rejection for this pending request.',
  review: 'Return this request for further human review.',
  acknowledge_review: 'Mark this review as in progress.',
  resolve_review: 'Record a review resolution without changing extracted facts.',
  start: 'Move this ticket to in progress.',
  acknowledge: 'Record that a first response already occurred outside the dashboard. This records SLA evidence.',
  resolve: 'Resolve this ticket and preserve its SLA history.',
  close: 'Close the resolved ticket.',
  reopen: 'Reopen the ticket and start a new SLA cycle.',
  request_retry: 'Record a scoped recovery request. Existing retry and delivery controls still apply.',
};
const outcomes: Record<string, string> = {
  stale: 'The record changed. Refresh before deciding again.',
  busy: 'Another transaction is updating this record. Try again shortly.',
  terminal: 'The request already has a decision.',
  expired: 'The approval deadline has passed.',
  unauthorized: 'This action is outside your authorized record scope.',
  ineligible: 'The requested transition is unavailable.',
  note_required: 'Enter a note of at least eight characters.',
  already_requested: 'Recovery was already requested for this version.',
  idempotency_conflict: 'This request key belongs to a different submission. Refresh the record.',
};

export function ActionPanel({ resource, id, refresh, expire, onComplete }: {
  resource: string; id: number; refresh: number; expire: () => void; onComplete: (message: string) => void;
}) {
  const route = 'actions/' + resource + '/' + id;
  const result = useQuery<Capabilities>(route, refresh, expire);
  const dialog = useRef<HTMLDialogElement>(null);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState('');
  const [choice, setChoice] = useState<{ action: string; version: string; key: string; csrf: string }>();

  function choose(action: string) {
    if (isShowcase) {
      setError('Operator mutations are disabled in the public showcase. Approval history below is precomputed.');
      return;
    }
    if (!result.data?.version || !result.data.csrf) return;
    setChoice({ action, version: result.data.version, key: crypto.randomUUID(), csrf: result.data.csrf });
    setError('');
    dialog.current?.showModal();
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (isShowcase) {
      setError('Operator mutations are disabled in the public showcase.');
      return;
    }
    if (!choice || pending) return;
    setPending(true);
    setError('');
    const note = String(new FormData(event.currentTarget).get('note') || '').trim();
    try {
      const response = await api<{ outcome: string; event_id: number }>(route, {
        method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Nexus-CSRF': choice.csrf },
        body: JSON.stringify({ action: choice.action, version: choice.version, request_key: choice.key, note, confirmed: true }),
      });
      dialog.current?.close();
      const state = response.outcome === 'held' ? 'Recovery held by delivery controls'
        : response.outcome === 'queued' ? 'Recovery request queued for an authorized native run' : 'Action completed';
      onComplete(state + ' · audit #' + response.event_id);
    } catch (problem) {
      if (problem instanceof ApiError && problem.status === 401) expire();
      else setError(problem instanceof ApiError && problem.outcome
        ? outcomes[problem.outcome] || display(problem.outcome)
        : problem instanceof Error ? problem.message : 'The action could not complete.');
    } finally {
      setPending(false);
    }
  }

  if (!result.data) return result.error ? <Panel title="Operator actions"><QueryState error={result.error} /></Panel> : null;
  const actions = isShowcase ? [] : result.data.actions;
  const history = result.data.history;
  if (!actions.length && !history.length && !isShowcase) return null;
  return <Panel title={isShowcase ? 'Approval / action history' : 'Operator actions'} note={isShowcase ? 'Precomputed history only. Live decisions are unavailable here.' : undefined}>
    {isShowcase && error && <p className="message error" role="alert">{error}</p>}
    {!!actions.length && <div className="segments">{actions.map(action =>
      <button key={action} onClick={() => choose(action)}>{labels[action] || display(action)}</button>)}</div>}
    {!!history.length && <ol className="operator-events">{history.map(item => <li key={item.event_id}>
      <span><strong>{labels[item.action] || display(item.action)}</strong><small>{item.actor} · {formatTime(item.occurred_at)} · #{item.event_id}</small></span>
      <Badge value={item.recovery_status || item.outcome} />
    </li>)}</ol>}
    {isShowcase && !history.length && <div className="empty">No precomputed approval events for this record.</div>}
    <dialog ref={dialog} className="action-dialog" onCancel={event => { if (pending) event.preventDefault(); }}>
      {choice && <form key={choice.key} onSubmit={submit}>
        <h2>{labels[choice.action]}</h2>
        <p>{explanations[choice.action]}</p>
        <label htmlFor="action-note">{choice.action === 'start' ? 'Operator note (optional)' : 'Operator note'}</label>
        <input id="action-note" name="note" type="text" maxLength={500} minLength={choice.action === 'start' ? undefined : 8} required={choice.action !== 'start'} disabled={pending} />
        {choice.action === 'acknowledge' && <label className="confirm-check"><input type="checkbox" required disabled={pending} /> An actual response occurred</label>}
        {error && <p className="message error" role="alert">{error}</p>}
        <div className="dialog-buttons"><button type="button" disabled={pending} onClick={() => dialog.current?.close()}>Cancel</button>
          <button type="submit" className="primary" disabled={pending}>{pending ? 'Submitting…' : 'Confirm action'}</button></div>
      </form>}
    </dialog>
  </Panel>;
}
