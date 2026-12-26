import { createHash } from 'node:crypto';
import { Buffer } from 'node:buffer';
import { stripVTControlCharacters } from 'node:util';
import { parseSeed, sheetIdPattern } from './preview-seed.ts';
import type { ChartBindings } from './preview-seed.ts';

export class PublishError extends Error {}

export function parsePublishArgs(args: string[]) {
  if (args.length === 0 || (args.length === 1 && args[0] === '--dry-run')) return null;
  if (args.length === 3 && args[0] === '--apply' && args[1] === '--confirm-db' && args[2]) return args[2];
  throw new PublishError('Usage: db:publish:remote [--dry-run | --apply --confirm-db <name:uuid>].');
}

export function isApplyAuthorized(confirmation: string | null, target: string): boolean {
  if (confirmation === null) return false;
  if (confirmation !== target) {
    throw new PublishError('Apply rejected: --confirm-db must match the exact PREVIEW_DB name:uuid.');
  }
  return true;
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value);
const validId = (id: unknown): id is string => typeof id === 'string' && id.length === 15 && sheetIdPattern.test(id);
const validChecksum = (value: unknown): value is string =>
  typeof value === 'string' && value.length === 64 && /^[0-9a-f]+$/.test(value);

export function parsePublishExport(text: string): ChartBindings[] {
  try {
    return parseSeed(text, ([, simai, , offset, checksum], bpmSource) => {
      if (!bpmSource) return false;
      // Keep Python's float token (including .0 and exponent spelling) from the pipeline export.
      const simaiAscii = JSON.stringify(simai).replace(/[\u007f-\uffff]/g, (char) =>
        `\\u${char.charCodeAt(0).toString(16).padStart(4, '0')}`);
      const canonical = `{"initialBpm":${bpmSource},"offsetMs":${offset},"simai":${simaiAscii}}`;
      return createHash('sha256').update(canonical, 'ascii').digest('hex') === checksum;
    }).flat();
  } catch (error) {
    // parseSeed only reports field categories and record positions, not values.
    if (error instanceof Error && /^(Invalid |Chart #)/.test(error.message)) throw new PublishError(error.message);
    throw new PublishError('Preview export validation failed.');
  }
}

export function compilerAcceptedRows(rows: ChartBindings[], response: unknown): ChartBindings[] {
  const invalid = () => new PublishError('Invalid accepted-ID report from the Flutter compiler.');
  if (!isRecord(response) || response.records !== rows.length || !Array.isArray(response.acceptedIds)
      || response.rejected !== rows.length - response.acceptedIds.length) throw invalid();
  const sourceIds = new Set(rows.map(([id]) => id));
  const accepted = new Set<string>();
  for (const id of response.acceptedIds) {
    if (!validId(id) || !sourceIds.has(id) || accepted.has(id)) throw invalid();
    accepted.add(id);
  }
  return rows.filter(([id]) => accepted.has(id));
}

type RemoteRows = Map<string, { checksum: string; active: 0 | 1 }>;
const pageSize = 500;

export function wranglerResults(response: unknown): unknown[] {
  if (!Array.isArray(response) || response.length !== 1 || !isRecord(response[0])
      || response[0].success !== true || !Array.isArray(response[0].results)) {
    throw new PublishError('Unexpected Wrangler D1 response.');
  }
  return response[0].results;
}

export function acknowledgeWranglerImport(stdout: string, count: number): unknown {
  // Wrangler 4.177's import spinner writes progress to stdout even with --json.
  const spinnerLine = /^(?:\u251c (?:Checking if file needs uploading|\u{1f300} Uploading .+)|\u2502(?: \u{1f300} Uploading complete\.)?)$/u;
  const lines = stdout.trimStart().split(/\r?\n/);
  const firstJson = lines.findIndex((line) => !spinnerLine.test(stripVTControlCharacters(line)));
  const unexpected = () => new PublishError('Unexpected Wrangler D1 import acknowledgment.');
  let response: unknown;
  if (firstJson < 0) throw unexpected();
  try { response = JSON.parse(lines.slice(firstJson).join('\n')); } catch { throw unexpected(); }
  const results = wranglerResults(response);
  const [summary] = results;
  const completion: unknown = Array.isArray(response) ? response[0] : undefined;
  if (results.length !== 1 || !isRecord(summary) || summary['Total queries executed'] !== count
      || !isRecord(completion) || typeof completion.finalBookmark !== 'string' || !completion.finalBookmark) {
    throw unexpected();
  }
  return summary['Rows written'];
}

export async function readRemoteRows(select: (sql: string) => Promise<unknown>): Promise<RemoteRows> {
  const rows: RemoteRows = new Map();
  let after = '';
  for (;;) {
    const where = after ? ` WHERE sheet_id > '${after}'` : '';
    const page = wranglerResults(await select(
      `SELECT sheet_id, checksum, active FROM chart_previews${where} ORDER BY sheet_id LIMIT ${pageSize}`,
    ));
    if (page.length > pageSize) throw new PublishError('Invalid D1 metadata page size.');
    for (const row of page) {
      if (!isRecord(row) || !validId(row.sheet_id) || row.sheet_id <= after || !validChecksum(row.checksum)
          || (row.active !== 0 && row.active !== 1)) throw new PublishError('Invalid D1 preview metadata.');
      after = row.sheet_id;
      rows.set(after, { checksum: row.checksum, active: row.active });
    }
    if (page.length < pageSize) return rows;
  }
}

export function planPublish(accepted: ChartBindings[], remote: RemoteRows) {
  const changed: ChartBindings[] = [];
  const counts = { insert: 0, update: 0, reactivate: 0, unchanged: 0, preserved: remote.size };
  for (const row of accepted) {
    const previous = remote.get(row[0]);
    if (previous) counts.preserved--;
    if (previous?.active === 1 && previous.checksum === row[4]) {
      counts.unchanged++;
      continue;
    }
    changed.push(row);
    counts[!previous ? 'insert' : previous.active === 0 ? 'reactivate' : 'update']++;
  }
  return { changed, counts };
}

const maxSqlBytes = 96 * 1024; // Below D1's 100 KB statement limit.
const maxBatchBytes = 512 * 1024;
const maxBatchRows = 50;

export function publishBatches(rows: ChartBindings[]): { sql: string; count: number }[] {
  // Hex literals keep arbitrary UTF-8, quotes and semicolons out of the SQL parser.
  const text = (value: string) => `CAST(X'${Buffer.from(value, 'utf8').toString('hex')}' AS TEXT)`;
  const batches: { sql: string; count: number }[] = [];
  let sql = '';
  let count = 0;
  for (const [id, simai, bpm, offset, checksum, updatedAt] of rows) {
    const statement = `INSERT INTO chart_previews (sheet_id, simai, initial_bpm, offset_ms, checksum, updated_at, active)
VALUES (${text(id)}, ${text(simai)}, ${bpm}, ${offset}, ${text(checksum)}, ${text(updatedAt)}, 1)
ON CONFLICT(sheet_id) DO UPDATE SET simai = excluded.simai, initial_bpm = excluded.initial_bpm,
  offset_ms = excluded.offset_ms, checksum = excluded.checksum, updated_at = excluded.updated_at, active = 1
WHERE chart_previews.active <> 1 OR chart_previews.checksum <> excluded.checksum;\n`;
    if (statement.length > maxSqlBytes) throw new PublishError('A planned chart exceeds the D1 SQL statement size limit.');
    if (count === maxBatchRows || sql.length + statement.length > maxBatchBytes) {
      batches.push({ sql, count });
      sql = '';
      count = 0;
    }
    sql += statement;
    count++;
  }
  if (count) batches.push({ sql, count });
  return batches;
}