import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { join } from 'node:path';
import { fileURLToPath, URL } from 'node:url';
import { compilerAcceptedRows } from '../scripts/preview-publisher.ts';
import { sheetIdPattern } from '../scripts/preview-seed.ts';

export const serviceDir = fileURLToPath(new URL('../', import.meta.url));
const mobileDir = fileURLToPath(new URL('../../mobile/', import.meta.url));
export const maxSimaiBytes = 40 * 1024;
export const hash = (text: string | Buffer) => createHash('sha256').update(text).digest('hex');
export const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value);
export const isSheetId = (id: unknown): id is string =>
  typeof id === 'string' && id.length === 15 && sheetIdPattern.test(id);

export class AdminError extends Error {
  readonly status: number;
  readonly code: string;
  constructor(status: number, code: string, message: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export type ChartInput = { simai: string; initialBpm: number; offsetMs: number };
export type ChartPayload = ChartInput & { checksum: string };
const initial = /^\(\s*([+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)\s*\)/;
const trailingSpace = /[\u0009-\u000d\u001c-\u0020\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+$/u;
const leadingSpace = /^[\u0009-\u000d\u001c-\u0020\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+/u;

// Python json.dumps uses float repr: .0 for whole fixed-point values and padded exponents.
function pythonFloat(value: number): string {
  if (value >= 1e16 || value < 1e-4) {
    const [mantissa, exponent] = value.toExponential().split('e');
    return `${mantissa}e${exponent![0]}${exponent!.slice(1).padStart(2, '0')}`;
  }
  return Number.isInteger(value) ? `${value}.0` : String(value);
}

export function canonicalChart({ simai: raw, initialBpm, offsetMs }: ChartInput): ChartPayload {
  if (Buffer.byteLength(raw) > maxSimaiBytes) throw new AdminError(413, 'chart_too_large', 'Simai exceeds 40 KiB.');
  const simai = raw.replace(/\r\n?/g, '\n').split('\n')
    .map((line) => line.split('||', 1)[0]!.replace(trailingSpace, '')).join('\n')
    .replace(leadingSpace, '').replace(trailingSpace, '');
  const opening = initial.exec(simai);
  if (!opening || !Number.isFinite(initialBpm) || initialBpm <= 0 || Number(opening[1]) !== initialBpm) {
    throw new AdminError(422, 'invalid_bpm', 'Initial BPM must be positive and match the opening BPM in Simai.');
  }
  if (!Number.isSafeInteger(offsetMs)) throw new AdminError(422, 'invalid_offset', 'Offset must be an integer in milliseconds.');
  if (/[\p{Cc}\p{Cs}]/u.test(simai.replace(/[\n\t]/g, '')) ||
      !/^\{\s*[1-9][0-9]*\s*\}/.test(simai.slice(opening[0].length).replace(leadingSpace, '')) ||
      !/,\s*E$/.test(simai)) {
    throw new AdminError(422, 'invalid_simai', 'Simai needs an opening subdivision, comma and E terminator, and no control characters.');
  }
  const ascii = JSON.stringify(simai).replace(/[\u007f-\uffff]/g, (char) =>
    `\\u${char.charCodeAt(0).toString(16).padStart(4, '0')}`);
  const checksum = hash(`{"initialBpm":${pythonFloat(initialBpm)},"offsetMs":${offsetMs},"simai":${ascii}}`);
  return { simai, initialBpm, offsetMs, checksum };
}

export function runQuiet(exe: string, args: string[], cwd: string, env: NodeJS.ProcessEnv, input?: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const child = execFile(exe, args, { cwd, env, windowsHide: true, timeout: 60_000, maxBuffer: 4 * 1024 * 1024 },
      (error, stdout) => error ? reject(new Error('Admin subprocess failed.')) : resolve(stdout));
    child.stdin?.on('error', () => {});
    child.stdin?.end(input);
  });
}

export type Compiler = (sheetId: string, payload: ChartPayload) => Promise<void>;
export const validateWithDart: Compiler = async (id, payload) => {
  const dart = process.env.PREVIEW_DART ?? (process.platform === 'win32' ? 'dart.exe' : 'dart');
  let accepted;
  try {
    const stdout = await runQuiet(dart, [join('tool', 'preview_validate.dart'), '--accepted-ids', '-'], mobileDir,
      process.env, JSON.stringify({ schemaVersion: 1, totalCharts: 1, charts: { [id]: payload } }));
    accepted = compilerAcceptedRows([[id, payload.simai, payload.initialBpm, payload.offsetMs, payload.checksum, '']],
      JSON.parse(stdout));
  } catch {
    throw new AdminError(503, 'compiler_unavailable', 'Dart validation is unavailable. Check PREVIEW_DART and run flutter pub get in mobile/.');
  }
  if (!accepted.length) throw new AdminError(422, 'compiler_rejected', 'The Simai compiler rejected this chart or its timing.');
};