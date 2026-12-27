import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { acknowledgeWranglerImport, wranglerResults } from '../scripts/preview-publisher.ts';
import { AdminError, hash, runQuiet, serviceDir } from './validation.ts';
import type { ChartPayload } from './validation.ts';

const columns = `p.sheet_id AS sheetId, p.initial_bpm AS initialBpm, p.offset_ms AS offsetMs,
  p.checksum, p.updated_at AS updatedAt, p.active, v.version AS activeVersion`;
const from = 'FROM chart_previews p LEFT JOIN active_preview_versions v ON p.sheet_id = v.sheet_id';
type Values = (number | string | null)[];
type SummaryRow = {
  sheetId: string; initialBpm: number; offsetMs: number; checksum: string;
  updatedAt: string; active: 0 | 1; activeVersion: number | null;
};
type DetailRow = SummaryRow & { simai: string };
type Sql = {
  read<T>(query: string, values: Values): Promise<T[]>;
  write(query: string, values: Values): Promise<void>;
};

export type Operation = 'create' | 'update' | 'hide' | 'restore';
export const conflict = () => new AdminError(409, 'conflict', 'The chart changed or is not in the required state. Reload it and try again.');

function present<T extends SummaryRow>({ active, activeVersion, ...row }: T) {
  const version = hash(JSON.stringify([row.sheetId, row.initialBpm, row.offsetMs, row.checksum, row.updatedAt, active, activeVersion]));
  return { ...row, active: active === 1, version };
}

export function createStore(sql: Sql) {
  const getRaw = async (sheetId: string) => (await sql.read<DetailRow>(
    `SELECT ${columns}, p.simai ${from} WHERE p.sheet_id = ?`, [sheetId]))[0];
  let lastWrite = 0;
  return {
    async list() {
      const rows: ReturnType<typeof present<SummaryRow>>[] = [];
      let after = '';
      for (;;) {
        const page = await sql.read<SummaryRow>(`SELECT ${columns} ${from}
          WHERE p.sheet_id > ? ORDER BY p.sheet_id LIMIT 500`, [after]);
        rows.push(...page.map(present));
        if (page.length < 500) return rows;
        after = page[page.length - 1]!.sheetId;
      }
    },
    async get(sheetId: string) {
      const row = await getRaw(sheetId);
      return row ? present(row) : null;
    },
    async change(operation: Operation, sheetId: string, expectedVersion: string | null, payload: ChartPayload | null) {
      const old = await getRaw(sheetId);
      if (operation === 'create' ? old : !old || present(old).version !== expectedVersion ||
          (operation === 'hide' && old.active !== 1) || (operation === 'restore' && old.active !== 0)) throw conflict();
      const active = operation === 'hide' ? 0 : operation === 'update' ? old!.active : 1;
      const timestamp = lastWrite = Math.max(Date.now(), lastWrite + 1, old ? (Date.parse(old.updatedAt) || 0) + 1 : 0);
      const updatedAt = new Date(timestamp).toISOString();
      if (!old) {
        if (!payload) throw new Error('Missing create payload.');
        await sql.write(`INSERT INTO chart_previews (sheet_id, simai, initial_bpm, offset_ms, checksum, updated_at, active)
          VALUES (?, ?, ?, ?, ?, ?, 1) ON CONFLICT(sheet_id) DO NOTHING`,
        [sheetId, payload.simai, payload.initialBpm, payload.offsetMs, payload.checksum, updatedAt]);
      } else {
        // Recheck the version fields in the UPDATE itself; validation and Wrangler can be slow.
        await sql.write(`UPDATE chart_previews SET ${payload ? 'simai = ?, initial_bpm = ?, offset_ms = ?, checksum = ?, ' : ''}
          updated_at = ?, active = ? WHERE sheet_id = ? AND updated_at = ? AND checksum = ? AND active = ?
          AND initial_bpm = ? AND offset_ms = ?
          AND (SELECT version FROM active_preview_versions WHERE sheet_id = ?) IS ?`,
        [...(payload ? [payload.simai, payload.initialBpm, payload.offsetMs, payload.checksum] : []),
          updatedAt, active, sheetId, old.updatedAt, old.checksum, old.active, old.initialBpm, old.offsetMs, sheetId, old.activeVersion]);
      }
      const result = await getRaw(sheetId);
      if (!result || result.updatedAt !== updatedAt || result.active !== active ||
          result.checksum !== (payload?.checksum ?? old?.checksum)) throw conflict();
      return present(result);
    },
  };
}

export type Store = ReturnType<typeof createStore>;

export function localStore(db: D1Database): Store {
  return createStore({
    async read<T>(query: string, values: Values) {
      return (await db.prepare(query).bind(...values).all<T>()).results;
    },
    async write(query, values) {
      const result = await db.prepare(query).bind(...values).run();
      if (!result.success) throw new Error('Local D1 write failed.');
      if (!result.meta.changes) throw conflict();
    },
  });
}

// Only fixed statements reach this adapter. Encode text as UTF-8 hex, not SQL string syntax.
function bindSql(query: string, values: Values): string {
  let index = 0;
  const result = query.replace(/\?/g, () => {
    const value = values[index++];
    if (value === null) return 'NULL';
    if (typeof value === 'number' && Number.isFinite(value)) return String(value);
    if (typeof value === 'string') return `CAST(X'${Buffer.from(value).toString('hex')}' AS TEXT)`;
    throw new Error('Invalid SQL binding.');
  });
  if (index !== values.length || Buffer.byteLength(result) > 96 * 1024) throw new Error('Invalid D1 statement size.');
  return result;
}

export type WranglerQuery = (sql: string, write: boolean) => Promise<string>;
export function productionStore(execute: WranglerQuery): Store {
  return createStore({
    async read<T>(query: string, values: Values) {
      return wranglerResults(JSON.parse(await execute(bindSql(query, values), false))) as T[];
    },
    async write(query, values) {
      const written = acknowledgeWranglerImport(await execute(bindSql(query, values), true), 1);
      if (written === 0) throw conflict();
      if (typeof written !== 'number' || !Number.isSafeInteger(written) || written < 0) {
        throw new Error('Unexpected Wrangler D1 mutation result.');
      }
    },
  });
}

const configPath = join(serviceDir, 'wrangler.jsonc');
export async function openLocal(isolated: boolean) {
  const { getPlatformProxy, unstable_splitSqlQuery } = await import('wrangler');
  const proxy = await getPlatformProxy<{ PREVIEW_DB: D1Database }>({
    configPath, persist: !isolated, remoteBindings: false, envFiles: [],
  });
  try {
    const db = proxy.env.PREVIEW_DB;
    if (isolated) {
      const migration = await readFile(join(serviceDir, 'migrations', '0001_chart_previews.sql'), 'utf8');
      await db.batch(unstable_splitSqlQuery(migration).map((query) => db.prepare(query)));
    }
    await db.prepare('SELECT revision FROM preview_state WHERE id = 1').first();
    return { store: localStore(db), db, dispose: () => proxy.dispose() };
  } catch (error) {
    await proxy.dispose();
    throw error;
  }
}

const quietEnv = {
  ...process.env, CI: 'true', WRANGLER_LOG: 'none', WRANGLER_WRITE_LOGS: 'false',
  WRANGLER_LOG_SANITIZE: 'true', WRANGLER_SEND_METRICS: 'false', WRANGLER_SEND_ERROR_REPORTS: 'false',
};

async function secureDirectory(dir: string) {
  if (process.platform !== 'win32') return; // mkdtemp is private on POSIX.
  const system32 = join(process.env.SystemRoot ?? 'C:\\Windows', 'System32');
  const sid = (await runQuiet(join(system32, 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
    ['-NoProfile', '-NonInteractive', '-Command', '[Security.Principal.WindowsIdentity]::GetCurrent().User.Value'], dir, quietEnv)).trim();
  if (!/^S-1-[0-9-]+$/.test(sid)) throw new Error('Cannot secure the Wrangler temp directory.');
  await runQuiet(join(system32, 'icacls.exe'), [dir, '/inheritance:r', '/grant:r', `*${sid}:(OI)(CI)F`], dir, quietEnv);
}

export async function openProduction() {
  const { experimental_readRawConfig } = await import('wrangler');
  const { rawConfig, redirected } = experimental_readRawConfig({ config: configPath });
  const bindings = rawConfig.d1_databases?.filter((db) => db.binding === 'PREVIEW_DB');
  const binding = bindings?.[0];
  const name = binding?.database_name;
  const id = binding?.database_id;
  const account = rawConfig.account_id ?? process.env.CLOUDFLARE_ACCOUNT_ID ?? process.env.CF_ACCOUNT_ID;
  if (redirected || bindings?.length !== 1 || typeof name !== 'string' || !/^[a-zA-Z0-9_-]+$/.test(name) ||
      typeof id !== 'string' || id.length !== 36 || !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(id) ||
      /^(?:00000000-0000-0000-0000-000000000000|11111111-1111-1111-1111-111111111111)$/.test(id) ||
      (account !== undefined && !/^[a-f0-9]{32}$/.test(account))) {
    throw new AdminError(503, 'production_config', 'Configure one real PREVIEW_DB binding in wrangler.jsonc.');
  }
  // Freeze the binding at startup. SQL payloads go in private files, never in process arguments.
  const target = `${name}:${id}`;
  const config = JSON.stringify({ account_id: account, send_metrics: false,
    d1_databases: [{ binding: 'PREVIEW_DB', database_name: name, database_id: id }] });
  const cli = join(serviceDir, 'node_modules', 'wrangler', 'wrangler-dist', 'cli.js');
  return { target, store: productionStore(async (sql, write) => {
    const dir = await mkdtemp(join(tmpdir(), 'soteriadx-admin-'));
    try {
      if (write) await secureDirectory(dir);
      const runtimeConfig = join(dir, 'wrangler.json');
      await writeFile(runtimeConfig, config, { flag: 'wx', mode: 0o600 });
      let args: string[];
      if (write) {
        const file = join(dir, 'change.sql');
        await writeFile(file, `${sql};\n`, { flag: 'wx', mode: 0o600 });
        args = ['--file', file, '--yes'];
      } else {
        args = ['--command', sql];
      }
      return await runQuiet(process.execPath, [cli, 'd1', 'execute', 'PREVIEW_DB', '--config', runtimeConfig,
        '--remote', '--json', ...args], dir, quietEnv);
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  }) };
}