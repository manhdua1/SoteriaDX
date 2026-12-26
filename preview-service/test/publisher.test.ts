import { createHash } from 'node:crypto';
import { applyD1Migrations } from 'cloudflare:test';
import { env } from 'cloudflare:workers';
import { beforeAll, expect, it, vi } from 'vitest';
import {
  acknowledgeWranglerImport, compilerAcceptedRows, isApplyAuthorized, parsePublishArgs, parsePublishExport,
  planPublish, publishBatches, readRemoteRows,
} from '../scripts/preview-publisher.ts';
import type { ChartBindings } from '../scripts/preview-seed.ts';

const first = 'dsht_23456789ab';
const second = 'dsht_jkmnpqrstv';
const date = '2026-01-01T00:00:00.000Z';
const checksum = 'a'.repeat(64);
const makeRow = (id: string, digest = checksum, simai = 'synthetic'): ChartBindings =>
  [id, simai, 120, -5, digest, date];
const result = (results: unknown[]) => [{ success: true, results }];

beforeAll(() => applyD1Migrations(env.PREVIEW_DB, env.TEST_MIGRATIONS));

it('requires explicit apply mode and an exact-target confirmation argument', () => {
  expect(parsePublishArgs([])).toBeNull();
  expect(parsePublishArgs(['--dry-run'])).toBeNull();
  expect(parsePublishArgs(['--apply', '--confirm-db', 'name:uuid'])).toBe('name:uuid');
  for (const args of [['--apply'], ['--confirm-db', 'name:uuid'], ['--dry-run', '--apply'], ['--local']]) {
    expect(() => parsePublishArgs(args)).toThrow('Usage');
  }
  expect(isApplyAuthorized(parsePublishArgs([]), 'name:uuid')).toBe(false);
  expect(isApplyAuthorized(parsePublishArgs(['--apply', '--confirm-db', 'name:uuid']), 'name:uuid')).toBe(true);
  for (const confirmation of ['wrong:uuid', 'name:wrong', 'uuid', 'name:uuid ']) {
    expect(() => isApplyAuthorized(confirmation, 'name:uuid')).toThrow('Apply rejected');
  }
});

it('checks the pipeline digest, including its float token and ASCII escaping', () => {
  for (const bpm of ['120.0', '121.125', '1e-07']) {
    const payload = `{"initialBpm":${bpm},"offsetMs":-5,"simai":"synthetic \\u00e9 \\ud83d\\ude00\\n"}`;
    const digest = createHash('sha256').update(payload).digest('hex');
    const text = `{"schemaVersion":1,"revision":1,"updatedAt":"${date}","totalCharts":1,`
      + `"charts":{"${first}":{${payload.slice(1, -1)},"sheetId":"${first}","checksum":"${digest}",`
      + `"updatedAt":"${date}","version":1}}}`;
    expect(parsePublishExport(text)).toEqual([makeRow(first, digest, 'synthetic \u00e9 \u{1f600}\n')]
      .map(([id, simai, , offset, checksum, timestamp]) => [id, simai, Number(bpm), offset, checksum, timestamp]));
    expect(() => parsePublishExport(text.replace('synthetic', 'private-data'))).toThrow('Invalid payload checksum');
    expect(() => parsePublishExport(text.replace('"totalCharts":1', '"totalCharts":0'))).toThrow('Invalid preview export count');
  }
});

it('only plans compiler-accepted rows and fails closed on malformed accepted-ID output', async () => {
  const rows = [makeRow(first), makeRow(second)];
  for (const response of [null, { records: 2, rejected: 0, acceptedIds: [first, first] },
    { records: 2, rejected: 1, acceptedIds: ['dsht_2222222222'] }, { records: 1, rejected: 0, acceptedIds: [first] },
    { records: 2, rejected: 0, acceptedIds: [first] }]) {
    expect(() => compilerAcceptedRows(rows, response)).toThrow('Invalid accepted-ID report');
  }
  const accepted = compilerAcceptedRows(rows, { records: 2, rejected: 1, acceptedIds: [first] });
  const remote = await readRemoteRows(async () => result([{ sheet_id: second, checksum, active: 0 }]));
  expect(planPublish(accepted, remote)).toEqual({ changed: [rows[0]],
    counts: { insert: 1, update: 0, reactivate: 0, unchanged: 0, preserved: 1 } });
});

it('accepts only ordered payload-free metadata and paginates using a validated sheet ID', async () => {
  const alphabet = '23456789abcdefghjkmnpqrstvwxyz';
  const page = Array.from({ length: 500 }, (_, i) => ({
    sheet_id: `dsht_22222222${alphabet[Math.floor(i / alphabet.length)]}${alphabet[i % alphabet.length]}`,
    checksum, active: 1,
  }));
  const select = vi.fn().mockResolvedValueOnce(result(page)).mockResolvedValueOnce(result([]));
  expect((await readRemoteRows(select)).size).toBe(500);
  expect(select.mock.calls.map(([sql]) => sql)).toEqual([
    'SELECT sheet_id, checksum, active FROM chart_previews ORDER BY sheet_id LIMIT 500',
    `SELECT sheet_id, checksum, active FROM chart_previews WHERE sheet_id > '${page.at(-1)?.sheet_id}' ORDER BY sheet_id LIMIT 500`,
  ]);
  for (const response of [[], [{ success: false, results: [] }], result([page[0], page[0]]),
    result([{ sheet_id: "'); --", checksum, active: 1 }]), result([{ sheet_id: first, checksum, active: true }])]) {
    await expect(readRemoteRows(async () => response)).rejects.toThrow();
  }
});

it('bounds future SQL files by row count, batch bytes and statement bytes', () => {
  expect(publishBatches(Array.from({ length: 51 }, () => makeRow(first))).map((batch) => batch.count))
    .toEqual([50, 1]);
  const batches = publishBatches(Array.from({ length: 10 }, () => makeRow(first, checksum, 'a'.repeat(40_000))));
  expect(batches.map((batch) => batch.count)).toEqual([6, 4]);
  expect(batches.every((batch) => batch.sql.length <= 512 * 1024)).toBe(true);
  expect(() => publishBatches([makeRow(first, checksum, 'a'.repeat(50_000))])).toThrow('statement size limit');
});

const importSummary = {
  success: true, finalBookmark: 'synthetic-bookmark',
  results: [{ 'Total queries executed': 50, 'Rows read': 0, 'Rows written': 0, 'Database size (MB)': '0.01' }],
  meta: { duration: 1, rows_read: 0, rows_written: 0, size_after: 10_000 },
};
const importCheck = '\u251c Checking if file needs uploading\n\u2502\n';

it('acknowledges completed remote imports with or without Wrangler spinner output', () => {
  const json = JSON.stringify([importSummary], null, 2);
  const upload = '\u001b[90m\u251c\u001b[39m \u{1f300} Uploading synthetic.sql\n'
    + '\u2502 \u{1f300} Uploading complete.\n\u2502\n';
  for (const stdout of [json, importCheck + json, (importCheck + upload + json).replaceAll('\n', '\r\n')]) {
    expect(() => acknowledgeWranglerImport(stdout, 50)).not.toThrow();
  }
});

it('does not acknowledge failed, malformed, or incomplete remote imports', () => {
  const json = JSON.stringify([importSummary]);
  for (const stdout of [importCheck, importCheck + '{"error":{"text":"failed"}}',
    `unexpected output\n${json}`, `${json}\nunexpected output`,
    JSON.stringify([{ ...importSummary, success: false }]),
    JSON.stringify([{ ...importSummary, finalBookmark: '' }]),
    JSON.stringify([{ ...importSummary, results: [{ 'Total queries executed': 49 }] }]),
    JSON.stringify(result(importSummary.results)), json.slice(0, -1)]) {
    expect(() => acknowledgeWranglerImport(stdout, 50)).toThrow();
  }
});

it('round-trips escaped SQL in local D1 and preserves trigger versions, absent rows and idempotence', async () => {
  const db = env.PREVIEW_DB;
  const apply = async (rows: ChartBindings[]) => {
    for (const batch of publishBatches(rows)) {
      await db.batch(batch.sql.split(';\n').filter(Boolean).map((sql) => db.prepare(sql)));
    }
  };
  const read = () => readRemoteRows(async (sql) => [await db.prepare(sql).all()]);
  const revision = () => db.prepare('SELECT revision FROM preview_state').first('revision');
  const synthetic = "fixture '); DROP TABLE chart_previews; --\n\t\u00e9 \u{1f600}";
  const updated = makeRow(first, 'b'.repeat(64), synthetic);
  const other = makeRow(second);
  await apply([makeRow(first), other]);
  expect(await revision()).toBe(2);
  expect(planPublish([updated], await read()).counts).toEqual({ insert: 0, update: 1, reactivate: 0, unchanged: 0, preserved: 1 });
  await apply([updated]);
  expect(await db.prepare('SELECT simai FROM chart_previews WHERE sheet_id = ?').bind(first).first('simai')).toBe(synthetic);
  expect(await revision()).toBe(3);
  expect(planPublish([updated], await read()).changed).toEqual([]);
  await apply([updated]);
  expect(await revision()).toBe(3);
  await db.prepare('UPDATE chart_previews SET active = 0 WHERE sheet_id = ?').bind(first).run();
  expect(planPublish([updated], await read()).counts.reactivate).toBe(1);
  await apply([updated]);
  expect((await db.prepare('SELECT sheet_id, version FROM active_preview_versions ORDER BY sheet_id').all()).results)
    .toEqual([{ sheet_id: first, version: 5 }, { sheet_id: second, version: 2 }]);
});