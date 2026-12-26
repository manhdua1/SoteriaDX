import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { isObject, isSheetId, serviceDir } from './validation.ts';

const catalogUrl = 'https://miruku.dxrating.net/api/v1/dxdata';
export type CatalogEntry = {
  sheetId: string; title: string; artist: string; difficulty: string; type: 'dx' | 'std'; level: string | null;
};
export type Catalog = { source: 'cache' | 'public' | 'unavailable'; entries: Map<string, CatalogEntry> };

export function catalogEntries(root: unknown) {
  if (!isObject(root) || root.schemaVersion !== 1 || !Array.isArray(root.songs)) throw new Error('Invalid catalog snapshot.');
  const entries = new Map<string, CatalogEntry>();
  for (const song of root.songs) {
    if (!isObject(song) || typeof song.title !== 'string' || typeof song.artist !== 'string' || !Array.isArray(song.sheets)) continue;
    for (const sheet of song.sheets) {
      if (!isObject(sheet) || !isSheetId(sheet.id) || typeof sheet.difficulty !== 'string' ||
          (sheet.type !== 'dx' && sheet.type !== 'std')) continue;
      entries.set(sheet.id, { sheetId: sheet.id, title: song.title, artist: song.artist,
        difficulty: sheet.difficulty, type: sheet.type, level: typeof sheet.level === 'string' ? sheet.level : null });
    }
  }
  if (!entries.size) throw new Error('Empty catalog snapshot.');
  return entries;
}

export function loadCatalog(isolated: boolean): () => Promise<Catalog> {
  let pending: Promise<Catalog> | undefined;
  let retryAfter = Infinity;
  const cachePath = join(serviceDir, '..', 'data-pipeline', isolated ? 'demo' : 'state', 'dxdata.json');
  async function open(): Promise<Catalog> {
    try {
      const text = await readFile(cachePath, 'utf8');
      return { source: 'cache', entries: catalogEntries(JSON.parse(text.replace(/^\uFEFF/, ''))) };
    } catch {
      if (!isolated) {
        try {
          const response = await fetch(catalogUrl, {
            headers: { Accept: 'application/json' }, redirect: 'error', signal: AbortSignal.timeout(4000),
          });
          if (response.ok) return { source: 'public', entries: catalogEntries(await response.json()) };
        } catch { /* Chart IDs remain usable without metadata. */ }
      }
      retryAfter = Date.now() + 60_000;
      return { source: 'unavailable', entries: new Map() };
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