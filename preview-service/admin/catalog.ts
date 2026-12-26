import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { isObject, isSheetId, serviceDir } from './validation.ts';

const catalogUrl = 'https://miruku.dxrating.net/api/v1/dxdata';
export type CatalogEntry = {
  sheetId: string; title: string; artist: string; difficulty: string; type: 'dx' | 'std'; level: string | null;
};
export type Catalog = {
  source: 'cache' | 'public' | 'unavailable'; entries: Map<string, CatalogEntry>; ineligibleIds: Set<string>;
};
const previewDifficulties = new Set(['expert', 'exp', 'master', 'mas', 'remaster', 're:master', 're:mas']);

export function parseCatalog(root: unknown): Omit<Catalog, 'source'> {
  if (!isObject(root) || root.schemaVersion !== 1 || !Array.isArray(root.songs)) throw new Error('Invalid catalog snapshot.');
  const entries = new Map<string, CatalogEntry>();
  const ineligibleIds = new Set<string>();
  for (const song of root.songs) {
    if (!isObject(song) || !Array.isArray(song.sheets)) continue;
    for (const sheet of song.sheets) {
      if (!isObject(sheet) || !isSheetId(sheet.id)) continue;
      const { type } = sheet;
      const regular = type === 'dx' || type === 'std';
      if (!regular || typeof sheet.difficulty !== 'string' || !previewDifficulties.has(sheet.difficulty.trim().toLowerCase())) {
        ineligibleIds.add(sheet.id);
      }
      if (!regular || typeof sheet.difficulty !== 'string' || typeof song.title !== 'string' || typeof song.artist !== 'string') continue;
      entries.set(sheet.id, { sheetId: sheet.id, title: song.title, artist: song.artist,
        difficulty: sheet.difficulty, type, level: typeof sheet.level === 'string' ? sheet.level : null });
    }
  }
  if (!entries.size && !ineligibleIds.size) throw new Error('Empty catalog snapshot.');
  return { entries, ineligibleIds };
}

export function loadCatalog(isolated: boolean): () => Promise<Catalog> {
  let pending: Promise<Catalog> | undefined;
  let retryAfter = Infinity;
  const cachePath = join(serviceDir, '..', 'data-pipeline', isolated ? 'demo' : 'state', 'dxdata.json');
  async function open(): Promise<Catalog> {
    try {
      const text = await readFile(cachePath, 'utf8');
      return { source: 'cache', ...parseCatalog(JSON.parse(text.replace(/^\uFEFF/, ''))) };
    } catch {
      if (!isolated) {
        try {
          const response = await fetch(catalogUrl, {
            headers: { Accept: 'application/json' }, redirect: 'error', signal: AbortSignal.timeout(4000),
          });
          if (response.ok) return { source: 'public', ...parseCatalog(await response.json()) };
        } catch { /* Chart IDs remain usable without metadata. */ }
      }
      retryAfter = Date.now() + 60_000;
      return { source: 'unavailable', entries: new Map(), ineligibleIds: new Set() };
    }
  }
  return () => {
    if (!pending || Date.now() >= retryAfter) {
      retryAfter = Infinity;
      pending = open();
    }
    return pending;
  };
}