import { readFile } from 'node:fs/promises';
import { fileURLToPath, URL } from 'node:url';
import { parseSeed, seedPreviews } from './preview-seed.ts';

async function main() {
  if (process.argv.length !== 2) throw new Error('Usage: npm run db:seed:local (no arguments).');
  const input = new URL('../../data-pipeline/output/previews.json', import.meta.url);
  let text: string;
  try {
    text = new TextDecoder('utf-8', { fatal: true }).decode(await readFile(input));
  } catch {
    throw new Error('Cannot read ../data-pipeline/output/previews.json as UTF-8.');
  }
  const batches = parseSeed(text);

  try {
    const { getPlatformProxy } = await import('wrangler');
    const proxy = await getPlatformProxy<{ PREVIEW_DB: D1Database }>({
      configPath: fileURLToPath(new URL('../wrangler.jsonc', import.meta.url)),
      persist: true,
      remoteBindings: false,
      envFiles: [],
    });
    try {
      const { total, changed, unchanged, before, after } = await seedPreviews(proxy.env.PREVIEW_DB, batches);
      console.log(`Local seed: ${total} charts, ${changed} changed, ${unchanged} unchanged; revision ${before} -> ${after}.`);
    } finally {
      await proxy.dispose();
    }
  } catch {
    // Underlying client errors can include bound data. Do not print them.
    throw new Error('Local D1 seed failed. Check local migrations and stop dev before retrying; completed batches are retained.');
  }
}

main().catch((error: Error) => {
  console.error(error.message);
  process.exitCode = 1;
});