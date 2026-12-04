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

  const pathOnly = key.split('?')[0];
  const parts = pathOnly.split('/');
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
