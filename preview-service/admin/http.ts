import { randomBytes, timingSafeEqual } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import type { IncomingMessage, ServerResponse } from 'node:http';
import { join } from 'node:path';
import { TextDecoder } from 'node:util';
import type { Catalog } from './catalog.ts';
import { conflict } from './store.ts';
import type { Operation, Store } from './store.ts';
import { AdminError, canonicalChart, hash, isObject, isSheetId, serviceDir } from './validation.ts';
import type { ChartInput, Compiler } from './validation.ts';

const host = '127.0.0.1';
const staticFiles = new Map([
  ['/', ['index.html', 'text/html; charset=utf-8']],
  ['/index.html', ['index.html', 'text/html; charset=utf-8']],
  ['/app.js', ['app.js', 'text/javascript; charset=utf-8']],
  ['/styles.css', ['styles.css', 'text/css; charset=utf-8']],
] as const);
const token = () => randomBytes(32).toString('hex');
const isToken = (value: unknown): value is string => typeof value === 'string' && /^[0-9a-f]{64}$/.test(value) && value.length === 64;
const header = (request: IncomingMessage, name: string) => {
  const values = request.headersDistinct[name];
  return values?.length === 1 ? values[0] : undefined;
};
const isOperation = (value: unknown): value is Operation =>
  value === 'create' || value === 'update' || value === 'hide' || value === 'restore';
const badBody = () => new AdminError(400, 'invalid_body', 'Unexpected or missing JSON fields.');
const notFound = () => new AdminError(404, 'not_found', 'Not found.');
const denied = () => new AdminError(403, 'forbidden', 'This request is not allowed.');
const confirmError = () => new AdminError(403, 'confirmation_required', 'Obtain a fresh Production confirmation for this exact action.');

async function readJson(request: IncomingMessage): Promise<Record<string, unknown>> {
  if (!/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(header(request, 'content-type') ?? '')) {
    throw new AdminError(415, 'content_type', 'Send application/json.');
  }
  const maxBody = 256 * 1024;
  const tooLarge = () => new AdminError(413, 'body_too_large', 'JSON body exceeds 256 KiB.');
  if (Number(header(request, 'content-length')) > maxBody) throw tooLarge();
  const chunks: Buffer[] = [];
  let total = 0;
  for await (const chunk of request.iterator({ destroyOnReturn: false })) {
    total += chunk.length;
    if (total > maxBody) throw tooLarge();
    chunks.push(chunk);
  }
  let body: unknown;
  try {
    body = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks)));
  } catch { throw badBody(); }
  if (!isObject(body)) throw badBody();
  return body;
}

function exactKeys(value: Record<string, unknown>, keys: string[]) {
  return Object.keys(value).length === keys.length && keys.every((key) => Object.hasOwn(value, key));
}

function mutation(operation: Operation, sheetId: string | undefined, body: Record<string, unknown>) {
  const saves = operation === 'create' || operation === 'update';
  const create = operation === 'create';
  const id = create ? body.sheetId : sheetId;
  const keys = [create ? 'sheetId' : 'version', ...(saves ? ['simai', 'initialBpm', 'offsetMs'] : [])];
  if (!exactKeys(body, keys) || !isSheetId(id) || (!create && !isToken(body.version))) throw badBody();
  const version = create ? null : body.version as string;
  let chart: ChartInput | null = null;
  if (saves) {
    const { simai, initialBpm, offsetMs } = body;
    if (typeof simai !== 'string' || typeof initialBpm !== 'number' || typeof offsetMs !== 'number') throw badBody();
    chart = { simai, initialBpm, offsetMs };
  }
  return { operation, sheetId: id, version, chart };
}

type AdminOptions = {
  mode: 'local' | 'test' | 'production'; target: string; store: Store;
  catalog: () => Promise<Catalog>; compile: Compiler; now?: () => number;
};
type Confirmation = { digest: string; expiresAt: number };
const confirmationLifetime = 60_000;

export function adminServer({ mode, target, store, catalog, compile, now = Date.now }: AdminOptions) {
  const csrfToken = token();
  const confirmations = new Map<string, Confirmation>();
  const production = mode === 'production';
  const fingerprint = (action: ReturnType<typeof mutation>) => hash(JSON.stringify([target, action]));
  async function checkEligibility({ operation, sheetId }: ReturnType<typeof mutation>) {
    if (operation !== 'create' && operation !== 'restore') return;
    const metadata = await catalog();
    if (metadata.ineligibleIds.has(sheetId)) {
      throw new AdminError(422, 'ineligible_sheet', 'Only DX or STD Expert, Master and Re:MASTER sheets can be created or restored.');
    }
    return metadata;
  }
  const saveJson = (response: ServerResponse, status: number, value: unknown) => {
    response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
    response.end(JSON.stringify(value));
  };

  async function handle(request: IncomingMessage, response: ServerResponse) {
    const address = server.address();
    if (!address || typeof address === 'string') throw denied();
    const authority = `${host}:${address.port}`;
    const origin = header(request, 'origin');
    const fetchSite = header(request, 'sec-fetch-site');
    if (header(request, 'host') !== authority || request.socket.remoteAddress !== host ||
        (request.headersDistinct.origin !== undefined && origin !== `http://${authority}`) ||
        (request.headersDistinct['sec-fetch-site'] !== undefined && fetchSite !== 'same-origin' && fetchSite !== 'none')) throw denied();
    const path = request.url;
    if (!path?.startsWith('/')) throw notFound();
    const method = request.method;
    if (method === 'GET' || method === 'HEAD') {
      const file = staticFiles.get(path as Parameters<typeof staticFiles.get>[0]);
      if (file) {
        const [name, mime] = file;
        let content;
        try { content = await readFile(join(serviceDir, 'admin', 'public', name)); }
        catch { throw new AdminError(404, 'asset_missing', `Admin UI asset ${name} has not been installed.`); }
        response.writeHead(200, { 'Content-Type': mime, 'Content-Length': content.length });
        response.end(method === 'HEAD' ? undefined : content);
        return;
      }
    }
    if (method === 'GET' && path === '/api/session') {
      return saveJson(response, 200, { mode, target, csrfToken, confirmationTtlMs: production ? confirmationLifetime : null });
    }
    if (method === 'GET' && path === '/api/charts') {
      const [rows, metadata] = await Promise.all([store.list(), catalog()]);
      const ids = new Set(rows.map((row) => row.sheetId));
      return saveJson(response, 200, { catalogSource: metadata.source,
        records: rows.map((row) => ({ ...row, metadata: metadata.entries.get(row.sheetId) ?? null })),
        unassigned: [...metadata.entries.values()].filter(({ sheetId }) => !ids.has(sheetId) && !metadata.ineligibleIds.has(sheetId)) });
    }
    const parts = /^\/api\/charts\/([^/]+)(?:\/(hide|restore))?$/.exec(path);
    const id = parts?.[1];
    const suffix = parts?.[2];
    if (id && !isSheetId(id)) throw notFound();
    if (method === 'GET' && id && !suffix) {
      const row = await store.get(id);
      if (!row) throw notFound();
      const metadata = (await catalog()).entries.get(id) ?? null;
      return saveJson(response, 200, { record: { ...row, metadata } });
    }
    const confirmationRequest = method === 'POST' && path === '/api/confirm';
    const operation = method === 'POST' && path === '/api/charts' ? 'create'
      : method === 'PUT' && id && !suffix ? 'update' : method === 'POST' && isOperation(suffix) ? suffix : null;
    if (!confirmationRequest && !operation) throw notFound();
    const csrf = header(request, 'x-csrf-token');
    if (origin === undefined || !isToken(csrf) || !timingSafeEqual(Buffer.from(csrf), Buffer.from(csrfToken))) throw denied();
    const body = await readJson(request);
    if (confirmationRequest) {
      if (!production) throw notFound();
      if (!exactKeys(body, ['operation', 'sheetId', 'body']) || !isOperation(body.operation) ||
          !isSheetId(body.sheetId) || !isObject(body.body)) throw badBody();
      const action = mutation(body.operation, body.sheetId, body.body);
      if (action.sheetId !== body.sheetId) throw badBody();
      await checkEligibility(action);
      const issuedAt = now();
      for (const [key, entry] of confirmations) if (entry.expiresAt <= issuedAt) confirmations.delete(key);
      if (confirmations.size >= 64) throw new AdminError(429, 'too_many_confirmations', 'Wait for previous confirmations to expire.');
      const confirmationToken = token();
      const expiresAt = issuedAt + confirmationLifetime;
      confirmations.set(confirmationToken, { digest: fingerprint(action), expiresAt });
      return saveJson(response, 200, { confirmationToken, expiresAt, target });
    }
    if (!operation) throw notFound();
    const confirmationToken = header(request, 'x-production-confirmation');
    const confirmation = production && confirmationToken ? confirmations.get(confirmationToken) : undefined;
    if (production) {
      if (!confirmationToken || !confirmation) throw confirmError();
      confirmations.delete(confirmationToken);
      if (confirmation.expiresAt <= now()) throw confirmError();
    }
    const action = mutation(operation, id, body);
    if (production && confirmation?.digest !== fingerprint(action)) throw confirmError();
    const actionCatalog = await checkEligibility(action);
    let chart = action.chart;
    if (operation === 'restore') {
      const old = await store.get(action.sheetId);
      if (!old || old.active || old.version !== action.version) throw conflict();
      chart = old;
    }
    const payload = chart ? canonicalChart(chart) : null;
    if (payload) await compile(action.sheetId, payload);
    const record = await store.change(operation, action.sheetId, action.version, payload);
    const metadata = (actionCatalog ?? await catalog()).entries.get(action.sheetId) ?? null;
    return saveJson(response, operation === 'create' ? 201 : 200, { record: { ...record, metadata } });
  }

  const server = createServer({ requestTimeout: 15_000, headersTimeout: 10_000 }, (request, response) => {
    response.setHeader('Cache-Control', 'no-store');
    response.setHeader('X-Content-Type-Options', 'nosniff');
    response.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
    response.setHeader('Referrer-Policy', 'no-referrer');
    response.setHeader('Content-Security-Policy', "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'");
    void handle(request, response).catch((error: unknown) => {
      if (response.destroyed || response.headersSent) return;
      request.resume();
      const failure = error instanceof AdminError ? error : new AdminError(503, 'backend_unavailable',
        production ? 'Production D1 request failed. Check Wrangler authentication and reload before retrying.'
          : 'Local D1 request failed. Check the local migration and reload.');
      saveJson(response, failure.status, { error: { code: failure.code, message: failure.message } });
    });
  });
  return server;
}

export function listen(server: ReturnType<typeof adminServer>, port: number): Promise<string> {
  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, host, () => {
      server.off('error', reject);
      const address = server.address();
      if (!address || typeof address === 'string') return reject(new Error('Admin bind failed.'));
      resolve(`http://${host}:${address.port}`);
    });
  });
}