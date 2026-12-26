import { execFile } from 'node:child_process';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, URL } from 'node:url';
import {
  acknowledgeWranglerImport, compilerAcceptedRows, isApplyAuthorized, parsePublishArgs, parsePublishExport,
  planPublish, PublishError, publishBatches, readRemoteRows,
} from './preview-publisher.ts';

const service = fileURLToPath(new URL('../', import.meta.url));
const mobile = fileURLToPath(new URL('../../mobile/', import.meta.url));
const input = new URL('../../data-pipeline/output/previews.json', import.meta.url);
const wrangler = join(service, 'node_modules', 'wrangler', 'bin', 'wrangler.js');
const quietEnv = {
  ...process.env, CI: 'true', WRANGLER_LOG: 'log', WRANGLER_WRITE_LOGS: 'false',
  WRANGLER_LOG_SANITIZE: 'true', WRANGLER_SEND_METRICS: 'false', WRANGLER_SEND_ERROR_REPORTS: 'false',
};

function run(exe: string, args: string[], cwd: string, failure: string, source?: string): Promise<string> {
  return new Promise((resolve, reject) => {
    // Neither child stderr nor exceptions (which may include payloads) reach the terminal.
    const child = execFile(exe, args, {
      cwd, env: quietEnv, windowsHide: true, timeout: 300_000, maxBuffer: 4 * 1024 * 1024,
    }, (error, stdout) => error ? reject(new PublishError(failure)) : resolve(stdout));
    child.stdin?.on('error', () => {});
    child.stdin?.end(source);
  });
}

function decode(text: string, message: string): unknown {
  try { return JSON.parse(text); } catch { throw new PublishError(message); }
}

async function targetBinding() {
  try {
    const { experimental_readRawConfig } = await import('wrangler');
    const { rawConfig, redirected } = experimental_readRawConfig({ config: join(service, 'wrangler.jsonc') });
    const matches = rawConfig.d1_databases?.filter((entry) => entry.binding === 'PREVIEW_DB');
    const binding = matches?.[0];
    const name = binding?.database_name;
    const id = binding?.database_id;
    const account = rawConfig.account_id;
    if (redirected || matches?.length !== 1 || typeof name !== 'string' || !/^[a-zA-Z0-9_-]+$/.test(name)
        || typeof id !== 'string' || id.length !== 36 || !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(id)
        || /^(?:00000000-0000-0000-0000-000000000000|11111111-1111-1111-1111-111111111111)$/.test(id)
        || (account !== undefined && !/^[a-f0-9]{32}$/.test(account))) throw new Error();
    return { name, id, account };
  } catch {
    throw new PublishError('Configure exactly one real PREVIEW_DB binding in wrangler.jsonc.');
  }
}

async function makePrivate(dir: string) {
  if (process.platform !== 'win32') return; // mkdtemp creates a mode-0700 directory on POSIX.
  // Remove inherited Windows permissions before the directory can contain SQL files.
  const powershell = join(process.env.SystemRoot ?? 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
  const sid = (await run(powershell, ['-NoProfile', '-NonInteractive', '-Command',
    '[Security.Principal.WindowsIdentity]::GetCurrent().User.Value'], service, 'Cannot determine the current Windows user.')).trim();
  if (!/^S-1-[0-9-]+$/.test(sid)) throw new PublishError('Cannot determine the current Windows user.');
  await run(join(process.env.SystemRoot ?? 'C:\\Windows', 'System32', 'icacls.exe'),
    [dir, '/inheritance:r', '/grant:r', `*${sid}:(OI)(CI)F`], service, 'Cannot secure the publisher temporary directory.');
}

async function main() {
  const confirmation = parsePublishArgs(process.argv.slice(2));
  const { name, id, account } = await targetBinding();
  const target = `${name}:${id}`;
  const apply = isApplyAuthorized(confirmation, target);
  const text = await readFile(input).then((buffer) => new TextDecoder('utf-8', { fatal: true }).decode(buffer))
    .catch(() => { throw new PublishError('Cannot read ../data-pipeline/output/previews.json as UTF-8.'); });
  const rows = parsePublishExport(text);
  const accepted = compilerAcceptedRows(rows, decode(await run(
    process.env.PREVIEW_DART ?? (process.platform === 'win32' ? 'dart.exe' : 'dart'),
    ['tool/preview_validate.dart', '--accepted-ids', '-'], mobile,
    'Flutter compiler failed. Check PREVIEW_DART and run flutter pub get in mobile/.', text,
  ), 'Invalid accepted-ID JSON from the Flutter compiler.'));

  const dir = await mkdtemp(join(tmpdir(), 'soteriadx-publisher-'));
  try {
    if (apply) await makePrivate(dir);
    const config = join(dir, 'wrangler.json');
    // Freeze the resolved UUID for all child commands; do not copy unrelated bindings or secrets.
    await writeFile(config, JSON.stringify({ account_id: account, send_metrics: false,
      d1_databases: [{ binding: 'PREVIEW_DB', database_name: name, database_id: id }] }), { flag: 'wx', mode: 0o600 });
    const execute = (args: string[], message: string) => run(process.execPath,
      [wrangler, 'd1', 'execute', 'PREVIEW_DB', '--config', config, '--remote', '--json', ...args], dir, message,
    );
    const select = () => readRemoteRows(async (sql) => {
      const stdout = await execute(['--command', sql],
        'Remote D1 read failed. Check authenticated Wrangler access and the target migration.');
      return decode(stdout, 'Invalid Wrangler D1 JSON output.');
    });
    const remote = await select();
    const plan = planPublish(accepted, remote);
    const batches = publishBatches(plan.changed);
    console.log(JSON.stringify({ mode: apply ? 'apply' : 'dry-run', target,
      records: rows.length, accepted: accepted.length, rejected: rows.length - accepted.length,
      remote: remote.size, ...plan.counts, planned: plan.changed.length, batches: batches.length }));
    if (!apply || batches.length === 0) return;

    let submitted = 0;
    for (const batch of batches) {
      const file = join(dir, 'batch.sql');
      const failure = `Remote D1 apply stopped after ${submitted} rows in acknowledged batches. Rerun dry-run to reconcile.`;
      try {
        await writeFile(file, batch.sql, { flag: 'wx', mode: 0o600 });
        acknowledgeWranglerImport(await execute(['--file', file, '--yes'], failure), batch.count);
        submitted += batch.count;
      } catch {
        throw new PublishError(failure);
      } finally {
        await rm(file, { force: true });
      }
    }
    const remaining = planPublish(accepted, await select()).changed.length;
    console.log(JSON.stringify({ submitted, matched: accepted.length - remaining, remaining }));
    if (remaining) throw new PublishError('Remote rows did not converge. Review concurrent changes with another dry-run.');
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

main().catch((error: unknown) => {
  console.error(error instanceof PublishError ? error.message : 'Remote preview publisher failed.');
  process.exitCode = 1;
});