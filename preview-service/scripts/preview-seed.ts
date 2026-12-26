export type ChartBindings = [string, string, number, number, string, string];

const maxBatchRows = 50;
const maxBatchBytes = 512 * 1024;
const encoder = new TextEncoder();
export const sheetIdPattern = /^dsht_[23456789abcdefghjkmnpqrstvwxyz]{10}$/;
const timestampPattern = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function isCounter(value: unknown): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0;
}

function isTimestamp(value: unknown): value is string {
  if (typeof value !== 'string' || !timestampPattern.test(value)) return false;
  const date = new Date(value);
  return Number.isFinite(date.getTime()) && date.toISOString() === value;
}

export function parseSeed(
  text: string,
  verifyChecksum?: (values: ChartBindings, bpmSource: string) => boolean,
): ChartBindings[][] {
  let snapshot: unknown;
  const bpmSources = new WeakMap<object, string>();
  try {
    snapshot = verifyChecksum ? JSON.parse(text, function (key, value, context?: { source?: string }) {
      if (key === 'initialBpm' && typeof value === 'number' && context?.source) {
        bpmSources.set(this, context.source);
      }
      return value;
    }) : JSON.parse(text);
  } catch {
    throw new Error('Invalid preview export JSON.');
  }
  if (!isRecord(snapshot) || snapshot.schemaVersion !== 1 || !isCounter(snapshot.revision)
      || !isCounter(snapshot.totalCharts) || !isRecord(snapshot.charts)) {
    throw new Error('Invalid preview export metadata.');
  }
  const entries = Object.entries(snapshot.charts);
  if (entries.length !== snapshot.totalCharts
      || (entries.length === 0 ? snapshot.updatedAt !== null : !isTimestamp(snapshot.updatedAt))) {
    throw new Error('Invalid preview export count or timestamp.');
  }

  const batches: ChartBindings[][] = [];
  let batch: ChartBindings[] = [];
  let bytes = 0;
  for (const [index, [id, chart]] of entries.entries()) {
    if (id.length !== 15 || !sheetIdPattern.test(id) || !isRecord(chart) || chart.sheetId !== id) {
      throw new Error(`Invalid sheet ID at chart #${index + 1}.`);
    }
    const { simai, initialBpm, offsetMs, checksum, updatedAt, version } = chart;
    if (typeof simai !== 'string' || simai.trim().length === 0 || /[\p{Cc}\p{Cs}]/u.test(simai.replace(/[\n\t]/g, ''))
        || typeof initialBpm !== 'number' || !Number.isFinite(initialBpm) || initialBpm <= 0
        || typeof offsetMs !== 'number' || !Number.isSafeInteger(offsetMs)
        || typeof checksum !== 'string' || checksum.length !== 64 || !/^[0-9a-f]{64}$/.test(checksum)
        || !isTimestamp(updatedAt) || !isCounter(version) || version === 0 || version > snapshot.revision) {
      throw new Error(`Invalid fields at chart #${index + 1}.`);
    }
    const values: ChartBindings = [id, simai, initialBpm, offsetMs, checksum, updatedAt];
    const size = encoder.encode(JSON.stringify(values)).byteLength;
    if (size > maxBatchBytes) throw new Error(`Chart #${index + 1} exceeds the seed size limit.`);
    if (verifyChecksum && !verifyChecksum(values, bpmSources.get(chart) ?? '')) {
      throw new Error(`Invalid payload checksum at chart #${index + 1}.`);
    }
    if (batch.length === maxBatchRows || bytes + size > maxBatchBytes) {
      batches.push(batch);
      batch = [];
      bytes = 0;
    }
    batch.push(values);
    bytes += size;
  }
  if (batch.length > 0) batches.push(batch);
  return batches;
}

// Only changed rows fire the existing D1 triggers; source versions are never written.
const upsert = `INSERT INTO chart_previews
  (sheet_id, simai, initial_bpm, offset_ms, checksum, updated_at, active)
  VALUES (?1, ?2, ?3, ?4, ?5, ?6, 1)
  ON CONFLICT(sheet_id) DO UPDATE SET
    simai = excluded.simai, initial_bpm = excluded.initial_bpm, offset_ms = excluded.offset_ms,
    checksum = excluded.checksum, updated_at = excluded.updated_at, active = excluded.active
  WHERE chart_previews.simai IS NOT excluded.simai
    OR chart_previews.initial_bpm IS NOT excluded.initial_bpm
    OR chart_previews.offset_ms IS NOT excluded.offset_ms
    OR chart_previews.checksum IS NOT excluded.checksum
    OR chart_previews.updated_at IS NOT excluded.updated_at
    OR chart_previews.active IS NOT excluded.active`;

export async function seedPreviews(db: D1Database, batches: ChartBindings[][]) {
  const readRevision = async () => {
    const revision = await db.prepare('SELECT revision FROM preview_state WHERE id = 1').first('revision');
    if (!isCounter(revision)) throw new Error('Missing or invalid local preview revision.');
    return revision;
  };
  const before = await readRevision();
  const statement = db.prepare(upsert);
  let changed = 0;
  let total = 0;
  for (const batch of batches) {
    const results = await db.batch(batch.map((values) => statement.bind(...values)));
    // D1 includes trigger side effects in changes; each statement owns one chart.
    changed += results.filter((result) => result.meta.changes > 0).length;
    total += batch.length;
  }
  return { total, changed, unchanged: total - changed, before, after: await readRevision() };
}