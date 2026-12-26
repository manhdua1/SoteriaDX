import assert from 'node:assert/strict';
import { request } from 'node:http';
import { test } from 'node:test';
import { catalogEntries, loadCatalog } from './catalog.ts';
import { adminServer, listen } from './http.ts';
import { openLocal, productionStore } from './store.ts';
import { canonicalChart, validateWithDart } from './validation.ts';
import type { Compiler } from './validation.ts';
import type { Operation, Store, WranglerQuery } from './store.ts';

const id = 'dsht_2222222222';
const otherId = 'dsht_3333333333';
const chart = { simai: '(120){4}1,\r\n2,E || remove this comment', initialBpm: 120, offsetMs: -25 };
const newChart = { sheetId: id, ...chart };
type TestRecord = { active: boolean; version: string; simai?: string; offsetMs: number; metadata: { title: string } };
type TestBody = {
  mode: string; csrfToken: string; confirmationTtlMs: number; target: string; confirmationToken: string;
  record: TestRecord; records: TestRecord[]; unassigned: { sheetId: string }[]; error: { code: string };
};

async function start(store: Store, production = false, compile: Compiler = validateWithDart, now = Date.now, target = 'mock:db') {
  const server = adminServer({ mode: production ? 'production' : 'test', target: production ? target : 'disposable',
    store, catalog: loadCatalog(true), compile, now });
  const origin = await listen(server, 0);
  const session = await fetch(`${origin}/api/session`).then(async (r) => await r.json() as TestBody);
  const mutationHeaders = { origin, 'x-csrf-token': session.csrfToken, 'content-type': 'application/json' };
  const call = async (path: string, method = 'GET', body?: unknown, headers?: Record<string, string>) => {
    const response = await fetch(`${origin}${path}`, { method, headers: headers ?? (method === 'GET' ? {} : mutationHeaders),
      ...(body !== undefined ? { body: JSON.stringify(body) } : {}) });
    return { status: response.status, headers: response.headers, body: await response.json() as TestBody };
  };
  const confirm = async (operation: Operation, sheetId: string, body: unknown) => {
    const result = await call('/api/confirm', 'POST', { operation, sheetId, body });
    assert.equal(result.status, 200);
    assert.equal(result.body.target, target);
    return { ...mutationHeaders, 'x-production-confirmation': result.body.confirmationToken };
  };
  return { call, confirm, origin, session, mutationHeaders, close: () => new Promise<void>((resolve, reject) =>
    server.close((error) => error ? reject(error) : resolve())) };
}

test('canonical normalization and checksum match pipeline float JSON', () => {
  const record = canonicalChart(chart);
  assert.deepEqual(record, { simai: '(120){4}1,\n2,E', initialBpm: 120, offsetMs: -25,
    checksum: 'a94125f49868af4652cbbfd3532c06f78e9c7c0bfc600cc63cdd7251e0d334c6' });
  assert.equal(canonicalChart({ simai: '(1e-5){4},E', initialBpm: 1e-5, offsetMs: 0 }).checksum,
    '66984a27ef99b5e60b8b279e8079b58fe64f174a903da29cc5949118d43c1e4e');
  assert.throws(() => canonicalChart({ ...chart, initialBpm: 121 }), { code: 'invalid_bpm' });
  assert.throws(() => canonicalChart({ ...chart, offsetMs: 0.5 }), { code: 'invalid_offset' });
});

test('catalog includes lightweight metadata and ignores nonregular chart types', () => {
  const entries = catalogEntries({ schemaVersion: 1, songs: [{ title: 'Song', artist: 'Artist', sheets: [
    { id, type: 'dx', difficulty: 'expert', level: '12+', simai: 'ignore' }, { id: otherId, type: 'utage' },
  ] }] });
  assert.deepEqual([...entries.values()], [{ sheetId: id, title: 'Song', artist: 'Artist', type: 'dx', difficulty: 'expert', level: '12+' }]);
});

test('HTTP guards, real compiler, CRUD and migration triggers in disposable D1', async (t) => {
  const local = await openLocal(true);
  t.after(local.dispose);
  const app = await start(local.store);
  t.after(app.close);
  const { call, mutationHeaders, origin } = app;
  const path = `/api/charts/${id}`;
  assert.equal(app.session.mode, 'test');
  assert.equal((await call('/api/session', 'GET', undefined, { origin: 'http://example.invalid' })).status, 403);
  assert.equal((await call('/api/session', 'GET', undefined, { 'sec-fetch-site': 'cross-site' })).status, 403);
  const spoofedHost = await new Promise<number | undefined>((resolve, reject) => {
    request(`${origin}/api/session`, { headers: { host: 'example.invalid' } }, (res) => {
      res.resume(); resolve(res.statusCode);
    }).on('error', reject).end();
  });
  assert.equal(spoofedHost, 403);
  const preflight = await call('/api/charts', 'OPTIONS', undefined, { origin: 'http://example.invalid' });
  assert.equal(preflight.status, 403);
  assert.equal(preflight.headers.get('access-control-allow-origin'), null);
  assert.equal((await call('/api/charts', 'POST', newChart, { ...mutationHeaders, 'x-csrf-token': 'wrong' })).status, 403);
  const { origin: _origin, ...noOrigin } = mutationHeaders;
  assert.equal((await call('/api/charts', 'POST', newChart, noOrigin)).status, 403);
  assert.equal((await call('/api/charts', 'POST', newChart, { ...mutationHeaders, 'content-type': 'text/plain' })).status, 415);
  assert.equal((await call('/wrangler.jsonc')).status, 404);
  assert.equal((await call('/%2e%2e/package.json')).status, 404);
  const before = await call('/api/charts');
  assert.deepEqual(before.body.records, []);
  assert.ok(before.body.unassigned.some((entry: { sheetId: string }) => entry.sheetId === id));
  assert.equal((await call(path)).status, 404);

  for (const invalid of [{ ...newChart, simai: '(120){4}Q,E' }, { ...newChart, offsetMs: Number.MAX_SAFE_INTEGER }]) {
    const result = await call('/api/charts', 'POST', invalid);
    assert.equal(result.status, 422);
    assert.equal(result.body.error.code, 'compiler_rejected');
  }
  const created = await call('/api/charts', 'POST', newChart);
  assert.equal(created.status, 201);
  let { record } = created.body;
  assert.equal(record.simai, '(120){4}1,\n2,E');
  assert.equal(record.metadata.title, 'Fixture Alpha');
  assert.equal(record.active, true);
  assert.equal((await call('/api/charts', 'POST', newChart)).status, 409);
  const stale = record.version;
  assert.equal((await call(path, 'PUT', { version: stale, ...newChart })).status, 400);
  assert.equal((await call(path, 'PUT', { version: stale, ...chart, offsetMs: 100 })).status, 200);
  assert.equal((await call(`${path}/hide`, 'POST', { version: stale })).status, 409);
  record = (await call(path)).body.record;
  assert.equal(record.offsetMs, 100);
  const hidden = await call(`${path}/hide`, 'POST', { version: record.version });
  assert.equal(hidden.status, 200);
  assert.equal(hidden.body.record.active, false);
  const list = (await call('/api/charts')).body;
  assert.equal(list.records[0]?.active, false);
  assert.equal(list.records[0]?.simai, undefined);
  assert.ok(!list.unassigned.some((entry: { sheetId: string }) => entry.sheetId === id));
  assert.equal(await local.db.prepare('SELECT version FROM active_preview_versions').first(), null);

  await local.db.prepare('UPDATE chart_previews SET simai = ?, updated_at = ? WHERE sheet_id = ?')
    .bind('(120){4}Q,E', '2000-01-01T00:00:00.000Z', id).run();
  const modified = (await call(path)).body.record;
  const refused = await call(`${path}/restore`, 'POST', { version: modified.version });
  assert.equal(refused.status, 422);
  assert.equal(refused.body.error.code, 'compiler_rejected');
  assert.equal((await call(path)).body.record.active, false);
  const edited = await call(path, 'PUT', { ...chart, version: modified.version });
  assert.equal(edited.status, 200);
  assert.equal(edited.body.record.active, false);
  const restored = await call(`${path}/restore`, 'POST', { version: edited.body.record.version });
  assert.equal(restored.status, 200);
  assert.equal(restored.body.record.active, true);
  assert.equal(await local.db.prepare('SELECT version FROM active_preview_versions').first('version'), 6);
  assert.equal(await local.db.prepare('SELECT revision FROM preview_state').first('revision'), 6);

  const concurrent = await Promise.all([0, 1].map((offsetMs) => call(path, 'PUT', { ...chart, offsetMs,
    version: restored.body.record.version })));
  assert.deepEqual(concurrent.map(({ status }) => status).sort(), [200, 409]);
});

test('every Production mutation requires a short-lived, single-use, action-bound confirmation', async (t) => {
  const { db, dispose } = await openLocal(true);
  t.after(dispose);
  let writes = 0;
  let race = false;
  const execute: WranglerQuery = async (sql, write) => {
    // Use a disposable SQLite-backed D1 for mocked Wrangler. No real command can run here.
    if (write && race) {
      await db.prepare('UPDATE chart_previews SET offset_ms = 1000 WHERE sheet_id = ?').bind(id).run();
      race = false;
    }
    const result = await db.prepare(sql).all();
    if (!write) return JSON.stringify([{ success: true, results: result.results }]);
    writes++;
    assert.ok(!sql.includes('DROP TABLE') && !sql.includes(chart.simai));
    return JSON.stringify([{ success: true, results: [{ 'Total queries executed': 1, 'Rows written': result.meta.changes }],
      finalBookmark: 'mock-bookmark' }]);
  };
  let now = Date.now();
  const store = productionStore(execute);
  const app = await start(store, true, async () => {}, () => now);
  t.after(app.close);
  const secondTarget = await start(store, true, async () => {}, () => now, 'mock:another-db');
  t.after(secondTarget.close);
  const { call, confirm } = app;
  const path = `/api/charts/${id}`;
  const changedBody = { ...newChart, simai: "(120){4}1,';DROP TABLE chart_previews;--,E" };
  assert.equal((await call('/api/charts', 'POST', newChart)).status, 403);
  const wrongChart = await confirm('create', id, newChart);
  assert.equal((await call('/api/charts', 'POST', { ...newChart, sheetId: otherId }, wrongChart)).status, 403);
  assert.equal((await call('/api/charts', 'POST', newChart, wrongChart)).status, 403);
  assert.equal((await call('/api/charts', 'POST', changedBody, await confirm('create', id, newChart))).status, 403);
  const expired = await confirm('create', id, newChart);
  now += app.session.confirmationTtlMs;
  assert.equal((await call('/api/charts', 'POST', newChart, expired)).status, 403);
  const headers = await confirm('create', id, changedBody);
  assert.equal((await secondTarget.call('/api/charts', 'POST', changedBody, { ...secondTarget.mutationHeaders,
    'x-production-confirmation': headers['x-production-confirmation'] })).status, 403);
  assert.equal(writes, 0);
  const created = await call('/api/charts', 'POST', changedBody, headers);
  assert.equal(created.status, 201);
  assert.equal(created.body.record.simai, changedBody.simai);
  assert.equal((await call('/api/charts', 'POST', changedBody, headers)).status, 403);
  const update = { ...chart, version: created.body.record.version };
  assert.equal((await call(path, 'PUT', update)).status, 403);
  const updated = await call(path, 'PUT', update, await confirm('update', id, update));
  assert.equal(updated.status, 200);
  let state = { version: updated.body.record.version };
  assert.equal((await call(`${path}/hide`, 'POST', state)).status, 403);
  assert.equal((await call(`${path}/hide`, 'POST', state, await confirm('restore', id, state))).status, 403);
  const hidden = await call(`${path}/hide`, 'POST', state, await confirm('hide', id, state));
  assert.equal(hidden.status, 200);
  state = { version: hidden.body.record.version };
  assert.equal((await call(`${path}/restore`, 'POST', state)).status, 403);
  const restored = await call(`${path}/restore`, 'POST', state, await confirm('restore', id, state));
  assert.equal(restored.status, 200);
  assert.equal(writes, 4);
  const racedBody = { ...chart, version: restored.body.record.version };
  race = true;
  const raced = await call(path, 'PUT', racedBody, await confirm('update', id, racedBody));
  assert.equal(raced.status, 409);
  assert.equal(raced.body.error.code, 'conflict');
  assert.equal((await call(path)).body.record.offsetMs, 1000);
});