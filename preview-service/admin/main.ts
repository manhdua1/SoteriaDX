import { loadCatalog } from './catalog.ts';
import { adminServer, listen } from './http.ts';
import { openLocal, openProduction } from './store.ts';
import { AdminError, validateWithDart } from './validation.ts';

async function main() {
  const args = process.argv.slice(2);
  const valid = (args.length === 0 || (args.length === 1 && ['--test', '--production'].includes(args[0] ?? '')));
  if (!valid) throw new AdminError(400, 'usage', 'Usage: npm run admin -- [--test | --production]');
  const mode = args[0] === '--production' ? 'production' : args[0] === '--test' ? 'test' : 'local';
  const port = Number(process.env.PREVIEW_ADMIN_PORT ?? (mode === 'production' ? 8790 : mode === 'test' ? 8791 : 8789));
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new AdminError(400, 'usage', 'PREVIEW_ADMIN_PORT must be a TCP port between 1 and 65535.');
  }
  const database = mode === 'production'
    ? { ...await openProduction(), dispose: async () => {} }
    : { ...await openLocal(mode === 'test').catch(() => {
      throw new AdminError(503, 'local_config', mode === 'test' ? 'Cannot initialize isolated D1.'
        : 'Cannot open local D1. Run npm run db:migrate:local and stop other Wrangler processes.');
    }), target: mode === 'test' ? 'PREVIEW_DB (disposable)' : 'PREVIEW_DB (local)' };
  const server = adminServer({ mode, target: database.target, store: database.store,
    catalog: loadCatalog(mode === 'test'), compile: validateWithDart });
  try {
    const url = await listen(server, port);
    console.log(`Preview admin (${mode}): ${url}`);
  } catch {
    await database.dispose();
    throw new AdminError(503, 'bind_failed', 'Cannot bind the loopback admin port. Check PREVIEW_ADMIN_PORT.');
  }
  const close = () => server.close(() => void database.dispose().catch(() => { process.exitCode = 1; }));
  process.once('SIGINT', close);
  process.once('SIGTERM', close);
}

main().catch((error: unknown) => {
  console.error(error instanceof AdminError ? error.message : 'Admin startup failed.');
  process.exitCode = 1;
});