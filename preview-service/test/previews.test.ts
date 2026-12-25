import { applyD1Migrations } from 'cloudflare:test';
import { env, exports } from 'cloudflare:workers';
import { beforeAll, beforeEach, describe, expect, it } from 'vitest';

declare module 'cloudflare:workers' {
  namespace Cloudflare {
    interface Env {
      PREVIEW_DB: D1Database;
      TEST_MIGRATIONS: Parameters<typeof applyD1Migrations>[1];
    }
  }
}

const base = 'https://preview.test/api/v1/previews';
const sheet = 'dsht_23456789ab';
const other = 'dsht_jkmnpqrstv';
const fixture = {
  simai: '(120){4}1,3,5,7,E',
  initialBpm: 120.5,
  offsetMs: -125,
  checksum: 'synthetic-fixture-v1',
  updatedAt: '2026-01-01T00:00:00Z',
};

function insert(sheetId = sheet, active = 1) {
  return env.PREVIEW_DB.prepare(`INSERT INTO chart_previews
    (sheet_id, simai, initial_bpm, offset_ms, checksum, updated_at, active)
    VALUES (?, ?, ?, ?, ?, ?, ?)`).bind(sheetId, fixture.simai, fixture.initialBpm,
      fixture.offsetMs, fixture.checksum, fixture.updatedAt, active);
}

function get(key: string, condition?: string) {
  const headers = new Headers();
  if (condition !== undefined) headers.set('If-None-Match', condition);
  return exports.default.fetch(`${base}/${key}`, { headers });
}

function tag(response: Response) {
  const value = response.headers.get('ETag');
  if (!value) throw new Error('Missing response ETag');
  return value;
}

async function expectNotModified(response: Response, etag: string) {
  expect(response.status).toBe(304);
  expect(tag(response)).toBe(etag);
  expect(response.headers.get('Cache-Control')).toBe('public, no-cache');
  expect(response.body).toBeNull();
  expect(await response.text()).toBe('');
}

async function manifest(response: Response): Promise<{ revision: number; charts: Record<string, number> }> {
  expect(response.status).toBe(200);
  return response.json();
}

beforeAll(async () => {
  await applyD1Migrations(env.PREVIEW_DB, env.TEST_MIGRATIONS);
});

beforeEach(async () => {
  await env.PREVIEW_DB.prepare('DELETE FROM chart_previews').run();
});

describe('preview service (local D1)', () => {
  it('starts with an empty revision-zero manifest and no chart data', async () => {
    const response = await get('manifest');
    expect(await manifest(response)).toEqual({ revision: 0, charts: {} });
    const etag = tag(response);
    await expectNotModified(await get('manifest', etag), etag);
    expect((await get(sheet)).status).toBe(404);
  });

  it('returns the contract and only active sheets in the manifest', async () => {
    await env.PREVIEW_DB.batch([insert(), insert(other, 0)]);
    const index = await manifest(await get('manifest'));
    const response = await get(sheet);
    expect(response.status).toBe(200);
    expect(response.headers.get('Content-Type')).toBe('application/json; charset=UTF-8');
    const payload = await response.json<{ version: number }>();
    expect(payload).toEqual({ sheetId: sheet, ...fixture, version: expect.any(Number) });
    expect(index.charts).toEqual({ [sheet]: payload.version });
    expect(index.revision).toBeGreaterThan(payload.version);
    expect((await get(other)).status).toBe(404);
  });

  it('distinguishes malformed IDs from absent IDs and does not expose write routes', async () => {
    for (const id of ['dsht_23456789a1', 'dsht_23456789a0', 'dsht_23456789aI', 'dsht_23456789a',
      `${sheet}v`, `${sheet}%0A`, 'not-a-sheet', 'changes', 'x%27%20OR%201%3D1']) {
      expect((await get(id, '*')).status, id).toBe(400);
    }
    const missing = await get(sheet, '*');
    expect(missing.status).toBe(404);
    expect(missing.headers.get('ETag')).toBeNull();
    expect(missing.headers.get('Cache-Control')).toBe('no-store');
    for (const method of ['POST', 'PUT', 'PATCH', 'DELETE']) {
      expect((await exports.default.fetch(`${base}/${sheet}`, { method })).status).toBe(404);
    }
  });

  it('supports strong, weak, list and wildcard conditions for both representations', async () => {
    await insert().run();
    const manifestTag = tag(await get('manifest'));
    const previewTag = tag(await get(sheet));
    expect(manifestTag).not.toBe(previewTag);
    for (const [path, etag] of [['manifest', manifestTag], [sheet, previewTag]] as const) {
      for (const condition of [etag, `W/${etag}`, `"other,tag", W/${etag}`, `, ${etag}, ,`, '*']) {
        await expectNotModified(await get(path, condition), etag);
      }
      for (const condition of ['"stale"', `"fake,${etag}`, `${etag}, not-quoted`, `*, ${etag}`]) {
        const response = await get(path, condition);
        expect(response.status, condition).toBe(200);
        expect(tag(response)).toBe(etag);
      }
    }
  });

  it('invalidates on updates, deactivation, reactivation, deletion and reinsertion', async () => {
    await env.PREVIEW_DB.batch([insert(other), insert()]);
    const unchangedTag = tag(await get(other));
    let previous = await get('manifest');
    let index = await manifest(previous);
    let sheetTag = tag(await get(sheet));
    const steps = [
      [env.PREVIEW_DB.prepare('UPDATE chart_previews SET simai = ? WHERE sheet_id = ?')
        .bind('(120){4}2,E', sheet), true],
      [env.PREVIEW_DB.prepare('UPDATE chart_previews SET active = 0 WHERE sheet_id = ?').bind(sheet), false],
      [env.PREVIEW_DB.prepare('UPDATE chart_previews SET active = 1 WHERE sheet_id = ?').bind(sheet), true],
      [env.PREVIEW_DB.prepare('DELETE FROM chart_previews WHERE sheet_id = ?').bind(sheet), false],
      [insert(), true],
      [env.PREVIEW_DB.prepare('REPLACE INTO chart_previews SELECT * FROM chart_previews WHERE sheet_id = ?')
        .bind(sheet), true],
    ] as const;

    for (const [write, active] of steps) {
      await write.run();
      const next = await get('manifest', tag(previous));
      const nextIndex = await manifest(next);
      expect(tag(next)).not.toBe(tag(previous));
      expect(nextIndex.revision).toBeGreaterThan(index.revision);
      expect(nextIndex.charts[other]).toBe(index.charts[other]);
      await expectNotModified(await get(other, unchangedTag), unchangedTag);

      const response = await get(sheet, sheetTag);
      if (active) {
        expect(response.status).toBe(200);
        expect(tag(response)).not.toBe(sheetTag);
        const payload = await response.json<{ version: number; simai: string }>();
        expect(payload.version).toBe(nextIndex.revision);
        expect(nextIndex.charts[sheet]).toBe(payload.version);
        if (write === steps[0][0]) expect(payload.simai).toBe('(120){4}2,E');
        sheetTag = tag(response);
      } else {
        expect(response.status).toBe(404);
        expect(nextIndex.charts).not.toHaveProperty(sheet);
      }
      previous = next;
      index = nextIndex;
    }
  });

  it('rolls back revision and lookup changes if a batch write fails', async () => {
    await insert().run();
    const revision = tag(await get('manifest'));
    const version = tag(await get(sheet));
    await expect(env.PREVIEW_DB.batch([
      env.PREVIEW_DB.prepare('DELETE FROM chart_previews WHERE sheet_id = ?').bind(sheet),
      insert('bad-id'),
    ])).rejects.toThrow();
    await expectNotModified(await get('manifest', revision), revision);
    await expectNotModified(await get(sheet, version), version);
  });
});