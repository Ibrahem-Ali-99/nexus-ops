export const isShowcase = import.meta.env.VITE_SHOWCASE === '1';

export class ShowcaseError extends Error {
  constructor(public status: number, message: string, public outcome?: string) {
    super(message);
    this.name = 'ShowcaseError';
  }
}

export type ShowcaseMeta = {
  phase: string;
  disclosure: string;
  links: { github: string; ci: string; acceptance: string };
  source: { label: string; live_ai_workflows: boolean; acceptance_evidence: string };
};

type Manifest = {
  version: number;
  routes: Record<string, string>;
  fallback?: { session?: unknown; health?: unknown };
};

type MonitoringRow = { trace?: string; stage?: string; state?: string; workflow?: string };
type MonitoringPage = { items: MonitoringRow[]; has_next: boolean };

const monitoringLists = new Set(['monitoring/traces', 'monitoring/failures', 'monitoring/executions']);

let manifestPromise: Promise<Manifest> | null = null;
let metaPromise: Promise<ShowcaseMeta> | null = null;
const bodyCache = new Map<string, Promise<unknown>>();

function normalize(path: string): string {
  const trimmed = path.replace(/^\/+/, '').replace(/^api\//, '');
  const [rawPath, rawQuery = ''] = trimmed.split('?');
  const params = new URLSearchParams(rawQuery);
  // Workspace queries from the UI omit defaults the export baked in, and include blank
  // search/section params. Normalize to the export key shape.
  if (rawPath.startsWith('workspace/')) {
    const parts = rawPath.split('/');
    if (parts.length === 2) {
      if (!params.has('limit')) params.set('limit', '15');
      if (!params.has('page')) params.set('page', '1');
      if (params.get('search') === '') params.delete('search');
    } else if (parts.length === 3) {
      if (!params.has('limit')) params.set('limit', '20');
      if (!params.has('page')) params.set('page', '1');
      if (params.get('section') === '') params.delete('section');
    }
  }
  if (!params.toString()) return rawPath;
  const sorted = [...params.entries()].sort((a, b) => a[0].localeCompare(b[0]) || a[1].localeCompare(b[1]));
  return rawPath + '?' + new URLSearchParams(sorted).toString();
}

function loadManifest(): Promise<Manifest> {
  if (!manifestPromise) {
    manifestPromise = fetch('/showcase-data/manifest.json', { cache: 'no-store' }).then(async response => {
      if (!response.ok) throw new ShowcaseError(response.status, 'Showcase data manifest is unavailable.');
      return response.json() as Promise<Manifest>;
    });
  }
  return manifestPromise;
}

export function loadShowcaseMeta(): Promise<ShowcaseMeta> {
  if (!metaPromise) {
    metaPromise = fetch('/showcase-data/meta.json', { cache: 'no-store' }).then(async response => {
      if (!response.ok) throw new ShowcaseError(response.status, 'Showcase metadata is unavailable.');
      return response.json() as Promise<ShowcaseMeta>;
    });
  }
  return metaPromise;
}

async function loadBody(relative: string): Promise<unknown> {
  let pending = bodyCache.get(relative);
  if (!pending) {
    pending = fetch('/showcase-data/' + relative, { cache: 'no-store' }).then(async response => {
      if (!response.ok) throw new ShowcaseError(response.status, 'Showcase fixture could not load.');
      return response.json();
    });
    bodyCache.set(relative, pending);
  }
  return pending;
}

async function monitoringSnapshot(manifest: Manifest, route: string, params: URLSearchParams): Promise<MonitoringPage> {
  const days = params.get('days') || '0';
  const origin = params.get('origin') || 'all';
  const relative = manifest.routes[route + '?' + new URLSearchParams({ days, limit: '20', origin })];
  if (!relative) throw new ShowcaseError(404, 'This monitoring selection has no precomputed fixture.');
  const { items } = await loadBody(relative) as MonitoringPage;
  const search = (params.get('search') || '').trim().toLowerCase();
  const stage = params.get('stage');
  const state = params.get('state');
  return {
    items: Number(params.get('page') || 1) === 1 ? items.filter(row =>
      (!stage || row.stage === stage) && (!state || row.state === state)
      && (!search || [row.trace, row.stage, row.workflow].some(value => value?.toLowerCase().includes(search)))) : [],
    has_next: false,
  };
}

export async function showcaseApi<T>(path: string, init?: RequestInit): Promise<T> {
  const method = (init?.method || 'GET').toUpperCase();
  if (method !== 'GET' && method !== 'HEAD') {
    throw new ShowcaseError(
      403,
      'This public showcase is read-only. It uses precomputed records and does not run live AI workflows or operator mutations.',
    );
  }

  const key = normalize(path);
  const manifest = await loadManifest();
  const relative = manifest.routes[key];
  if (relative) return (await loadBody(relative)) as T;

  if (key === 'session' && manifest.fallback?.session) return manifest.fallback.session as T;
  if (key === 'health' && manifest.fallback?.health) return manifest.fallback.health as T;

  const [pathOnly, query] = key.split('?');
  const parts = pathOnly.split('/');
  if (monitoringLists.has(pathOnly)) {
    return await monitoringSnapshot(manifest, pathOnly, new URLSearchParams(query)) as T;
  }
  if (parts[0] === 'monitoring' && parts[1] === 'traces' && parts.length === 3) {
    const reference = decodeURIComponent(parts[2]);
    const defaults = new URLSearchParams({ days: '0', origin: 'all' });
    const [traces, failures] = await Promise.all([
      monitoringSnapshot(manifest, 'monitoring/traces', defaults),
      monitoringSnapshot(manifest, 'monitoring/failures', defaults),
    ]);
    const trace = traces.items.find(row => row.trace === reference);
    if (!trace) throw new ShowcaseError(404, 'This trace has no precomputed detail.');
    const [resource, id] = reference.split(':');
    const record = manifest.routes[`workspace/${resource}/${id}?limit=20&page=1`];
    return {
      trace,
      events: { items: failures.items.filter(row => row.trace === reference), has_next: false },
      links: record ? [{ resource, record_id: Number(id) }] : [],
    } as T;
  }
  if (parts[0] === 'workspace' && parts.length === 3) {
    const params = new URLSearchParams(query);
    const section = params.get('section');
    const record = manifest.routes[`${pathOnly}?limit=20&page=1`];
    if (record && section && params.get('page') === '1') {
      const detail = await loadBody(record) as { events: { items: { section: string }[] } };
      return {
        ...detail,
        events: { ...detail.events, items: detail.events.items.filter(event => event.section === section), has_next: false },
      } as T;
    }
  }
  if (parts[0] === 'workspace' && parts.length === 2) {
    return { items: [], page: 1, limit: 15, has_next: false } as T;
  }
  if (parts[0] === 'activity') {
    return { items: [], page: 1, limit: 10, has_next: false } as T;
  }
  if (parts[0] === 'actions') {
    return { enabled: false, actions: [], history: [], showcase_read_only: true } as T;
  }
  if (parts[0] === 'opportunities') {
    return { items: [] } as T;
  }

  throw new ShowcaseError(404, 'This showcase view has no precomputed fixture for the current filters.');
}
