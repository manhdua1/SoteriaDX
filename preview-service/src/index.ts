import { Hono } from 'hono';

type Bindings = { PREVIEW_DB: D1Database };
type CachedRow = { tag: string; body: string | null };

const sheetIdPattern = /^dsht_[23456789abcdefghjkmnpqrstvwxyz]{10}$/;

function parseIfNoneMatch(header: string | undefined): [number, string] {
  const value = (header ?? '').replace(/^[ \t]+|[ \t]+$/g, '');
  if (value === '*') return [1, '[]'];

  // Commas inside an opaque tag are data, not list delimiters.
  const item = /[ \t]*(?:(?:W\/)?"([\x21\x23-\x7e\x80-\xff]*)"[ \t]*)?(?:,|$)/y;
  const tags: string[] = [];
  while (item.lastIndex < value.length) {
    const match = item.exec(value);
    if (!match) return [0, '[]'];
    if (match[1] !== undefined) tags.push(match[1]);
  }
  return [0, JSON.stringify(tags)];
}

// SQLite only evaluates the selected CASE branch, in the same snapshot as the tag.
const manifestQuery = `
  SELECT 'manifest-' || revision AS tag,
    CASE WHEN ?1 OR EXISTS (
      SELECT 1 FROM json_each(?2) WHERE value = 'manifest-' || revision
    ) THEN NULL ELSE json_object(
      'revision', revision,
      'charts', (SELECT json_group_object(sheet_id, version) FROM active_preview_versions)
    ) END AS body
  FROM preview_state WHERE id = 1`;

const previewQuery = `
  SELECT 'preview-' || v.version AS tag,
    CASE WHEN ?1 OR EXISTS (
      SELECT 1 FROM json_each(?2) WHERE value = 'preview-' || v.version
    ) THEN NULL ELSE (
      SELECT json_object(
        'sheetId', p.sheet_id, 'simai', p.simai, 'initialBpm', p.initial_bpm,
        'offsetMs', p.offset_ms, 'version', v.version, 'checksum', p.checksum,
        'updatedAt', p.updated_at
      ) FROM chart_previews AS p WHERE p.sheet_id = v.sheet_id
    ) END AS body
  FROM active_preview_versions AS v WHERE v.sheet_id = ?3`;

function cachedResponse({ tag, body }: CachedRow): Response {
  const headers = new Headers({ ETag: `"${tag}"`, 'Cache-Control': 'public, no-cache' });
  if (body === null) return new Response(null, { status: 304, headers });
  headers.set('Content-Type', 'application/json; charset=UTF-8');
  return new Response(body, { headers });
}

const app = new Hono<{ Bindings: Bindings }>();
const path = '/api/v1/previews';

app.get(`${path}/manifest`, async (c) => {
  const conditions = parseIfNoneMatch(c.req.header('If-None-Match'));
  const row = await c.env.PREVIEW_DB.prepare(manifestQuery).bind(...conditions).first<CachedRow>();
  if (!row) return c.json({ error: 'Preview manifest is unavailable' }, 500);
  return cachedResponse(row);
});

app.get(`${path}/:sheetId`, async (c) => {
  const sheetId = c.req.param('sheetId');
  if (sheetId.length !== 15 || !sheetIdPattern.test(sheetId)) {
    return c.json({ error: 'Invalid sheet ID' }, 400, { 'Cache-Control': 'no-store' });
  }
  const conditions = parseIfNoneMatch(c.req.header('If-None-Match'));
  const row = await c.env.PREVIEW_DB.prepare(previewQuery)
    .bind(...conditions, sheetId).first<CachedRow>();
  if (!row) return c.json({ error: 'Preview not found' }, 404, { 'Cache-Control': 'no-store' });
  return cachedResponse(row);
});

export default app;