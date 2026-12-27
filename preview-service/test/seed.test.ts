import { applyD1Migrations } from 'cloudflare:test';
import { env } from 'cloudflare:workers';
import { beforeAll, expect, it } from 'vitest';
import { parseSeed, seedPreviews } from '../scripts/preview-seed.ts';

const sheetId = 'dsht_23456789ab';
const otherId = 'dsht_jkmnpqrstv';
const chart = {
  sheetId, simai: "synthetic '); DROP TABLE chart_previews; --\nfixture", initialBpm: 123.5,
  offsetMs: -50, checksum: 'a'.repeat(64), updatedAt: '2026-01-01T00:00:00.000Z', version: 9,
};

function snapshot(charts: Record<string, unknown>, revision = 25) {
  return JSON.stringify({
    schemaVersion: 1, revision, updatedAt: chart.updatedAt, totalCharts: Object.keys(charts).length, charts,
  });
}

beforeAll(async () => {
  await applyD1Migrations(env.PREVIEW_DB, env.TEST_MIGRATIONS);
});

it('rejects malformed exports without including chart data in errors', () => {
  expect(() => parseSeed('{private-data')).toThrow('Invalid preview export JSON.');
  expect(() => parseSeed(snapshot({ [sheetId]: chart }, 8))).toThrow('Invalid fields at chart #1.');
  expect(() => parseSeed(snapshot({ [sheetId]: { ...chart, sheetId: otherId } }))).toThrow('Invalid sheet ID');
  for (const patch of [{ initialBpm: 0 }, { offsetMs: 0.5 }, { checksum: 'private-data' },
    { updatedAt: '2026-02-30T00:00:00.000Z' }, { simai: '\0private-data' }]) {
    expect(() => parseSeed(snapshot({ [sheetId]: { ...chart, ...patch } }))).toThrow('Invalid fields at chart #1.');
  }
});

it('bounds batches by row count and encoded bytes', () => {
  const alphabet = '23456789abcdefghjkmnpqrstvwxyz';
  const charts = Object.fromEntries(Array.from({ length: 51 }, (_, i) => {
    const id = `dsht_22222222${alphabet[Math.floor(i / alphabet.length)]}${alphabet[i % alphabet.length]}`;
    return [id, { ...chart, sheetId: id }];
  }));
  expect(parseSeed(snapshot(charts)).map((batch) => batch.length)).toEqual([50, 1]);
  const simai = 'a'.repeat(300 * 1024);
  expect(parseSeed(snapshot({ [sheetId]: { ...chart, simai }, [otherId]: { ...chart, sheetId: otherId, simai } }))
    .map((batch) => batch.length)).toEqual([1, 1]);
  expect(() => parseSeed(snapshot({ [sheetId]: { ...chart, simai: simai.repeat(2) } }))).toThrow('seed size limit');
});

it('binds chart text as data, preserves absent rows and lets triggers own versions', async () => {
  const db = env.PREVIEW_DB;
  const both = parseSeed(snapshot({ [sheetId]: chart, [otherId]: { ...chart, sheetId: otherId } }));
  expect(await seedPreviews(db, both)).toEqual({ total: 2, changed: 2, unchanged: 0, before: 0, after: 2 });
  expect(await seedPreviews(db, both)).toEqual({ total: 2, changed: 0, unchanged: 2, before: 2, after: 2 });
  expect(await db.prepare('SELECT simai FROM chart_previews WHERE sheet_id = ?').bind(sheetId).first('simai'))
    .toBe(chart.simai);

  const updated = parseSeed(snapshot({ [sheetId]: { ...chart, offsetMs: 90 } }));
  expect(await seedPreviews(db, updated)).toEqual({ total: 1, changed: 1, unchanged: 0, before: 2, after: 3 });
  const versions = () => db.prepare('SELECT sheet_id, version FROM active_preview_versions ORDER BY sheet_id').all();
  expect((await versions()).results).toEqual([{ sheet_id: sheetId, version: 3 }, { sheet_id: otherId, version: 2 }]);

  await db.prepare('UPDATE chart_previews SET active = 0 WHERE sheet_id = ?').bind(sheetId).run();
  expect(await seedPreviews(db, updated)).toEqual({ total: 1, changed: 1, unchanged: 0, before: 4, after: 5 });
  expect((await versions()).results).toEqual([{ sheet_id: sheetId, version: 5 }, { sheet_id: otherId, version: 2 }]);
});