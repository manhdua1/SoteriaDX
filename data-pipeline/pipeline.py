"""Build local preview artifacts from explicitly supplied files."""

import argparse
from collections import defaultdict
from contextlib import closing
from datetime import datetime, timezone
from decimal import Decimal, DecimalException, localcontext, ROUND_HALF_UP
import gzip
import hashlib
import json
import math
import os
from pathlib import Path
import re
import sqlite3
import sys
import tempfile
import unicodedata
from urllib.request import HTTPRedirectHandler, Request, build_opener


ROOT = Path(__file__).resolve().parent
MIGRATION = ROOT.parent / 'preview-service/migrations/0001_chart_previews.sql'
CATALOG_URL = 'https://miruku.dxrating.net/api/v1/dxdata'
SHEET_ID = re.compile(r'dsht_[23456789abcdefghjkmnpqrstvwxyz]{10}')
MAX_SAFE_INT = 2**53 - 1
DIFFICULTIES = ('basic', 'advanced', 'expert', 'master', 'remaster')
PREVIEW_DIFFICULTIES = frozenset(DIFFICULTIES[2:])
IGNORED_DIFFICULTIES = frozenset(DIFFICULTIES[:2])
TYPES = {'std': 'std', 'standard': 'std', 'dx': 'dx', 'deluxe': 'dx'}
FIELD = re.compile(r'^[ \t]*&([A-Za-z][A-Za-z0-9_]*)[ \t]*=([^\n]*)', re.M)
INOTE = re.compile(r'inote_([2-6])')
IGNORED_MAIDATA_FIELDS = {f'{field}_{number}' for field in ('inote', 'type', 'sheetid')
                          for number in (2, 3)}
NUMBER = r'[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?'
INITIAL = re.compile(r'^\(\s*(' + NUMBER + r')\s*\)')
GRID = re.compile(r'\{\s*[1-9][0-9]*\s*\}')
END = re.compile(r',\s*E\s*$')
FIELDS = ('title', 'artist', 'type', 'difficulty')
OUTPUTS = {'previews.json', 'previews.json.gz', 'manifest.json', 'unmatched.json', 'report.json'}


class Rejected(ValueError):
    """A stable diagnostic code that does not expose chart contents."""


class NoRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise Rejected('duplicate_json_key')
        result[key] = value
    return result


def reject_constant(_value):
    raise Rejected('invalid_json_number')


def decode_json(text):
    return json.loads(text, object_pairs_hook=unique_keys, parse_constant=reject_constant)


def encode_json(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=True, separators=(',', ':'),
                      allow_nan=False).encode('ascii')


def normalized(value):
    if not isinstance(value, str):
        return ''
    return unicodedata.normalize('NFKC', value).casefold().strip()


def metadata(field, value):
    key = normalized(value)
    if field == 'type':
        key = TYPES.get(key, '')
    if field == 'difficulty':
        key = {'re:master': 'remaster', 're:mas': 'remaster', 'bas': 'basic',
               'adv': 'advanced', 'exp': 'expert', 'mas': 'master'}.get(key, key)
        if key not in DIFFICULTIES:
            key = ''
    return key


def load_catalog(path):
    if path is None:
        request = Request(CATALOG_URL, headers={'Accept': 'application/json'})
        with build_opener(NoRedirects).open(request, timeout=30) as response:
            root = decode_json(response.read().decode('utf-8-sig'))
    else:
        root = decode_json(path.read_text(encoding='utf-8-sig'))
    if (not isinstance(root, dict) or type(root.get('schemaVersion')) is not int
            or root['schemaVersion'] != 1 or not isinstance(root.get('songs'), list)):
        raise ValueError('Expected dxdata schemaVersion 1 with a songs array')

    by_id, by_key, seen = {}, defaultdict(list), set()
    for song in root['songs']:
        if (not isinstance(song, dict) or not isinstance(song.get('title'), str)
                or not isinstance(song.get('artist'), str)
                or not isinstance(song.get('sheets'), list)):
            raise ValueError('Invalid dxdata song metadata')
        for sheet in song['sheets']:
            if not isinstance(sheet, dict):
                raise ValueError('Invalid dxdata sheet metadata')
            sheet_id = sheet.get('id')
            if not isinstance(sheet_id, str) or not sheet_id or sheet_id in seen:
                raise ValueError('Invalid or duplicate dxdata sheet ID')
            seen.add(sheet_id)
            if not isinstance(sheet.get('type'), str) or not isinstance(sheet.get('difficulty'), str):
                raise ValueError('Invalid dxdata sheet type or difficulty')
            if sheet['type'] not in ('std', 'dx'):
                continue
            key = tuple(metadata(field, (sheet if field in ('type', 'difficulty') else song)[field])
                        for field in FIELDS)
            if not SHEET_ID.fullmatch(sheet_id) or not key[-1] or not key[0]:
                raise ValueError('Invalid regular dxdata sheet metadata')
            by_id[sheet_id] = key
            if all(key):
                by_key[key].append(sheet_id)
    if not by_id:
        raise ValueError('Catalog has no supported DX or Standard sheets')
    return by_id, by_key


def identify(record, catalog):
    by_id, by_key = catalog
    if 'sheetId' in record:
        sheet_id = record['sheetId']
        if not isinstance(sheet_id, str) or not SHEET_ID.fullmatch(sheet_id):
            raise Rejected('invalid_sheet_id')
        if sheet_id not in by_id:
            raise Rejected('unknown_sheet_id')
        for field, expected in zip(FIELDS, by_id[sheet_id]):
            if field in record:
                actual = metadata(field, record[field])
                if not actual or actual != expected:
                    raise Rejected('sheet_id_metadata_conflict')
        return sheet_id

    if any(not normalized(record.get(field)) for field in FIELDS):
        raise Rejected('missing_metadata')
    key = tuple(metadata(field, record[field]) for field in FIELDS)
    if not all(key):
        raise Rejected('invalid_metadata')
    matches = by_key.get(key, [])
    if len(matches) > 1:
        raise Rejected('ambiguous_metadata')
    if not matches:
        raise Rejected('unknown_metadata')
    return matches[0]


def positive_bpm(value):
    if type(value) not in (int, float, str):
        raise Rejected('invalid_initial_bpm')
    try:
        bpm = float(value)
    except (ValueError, OverflowError):
        raise Rejected('invalid_initial_bpm') from None
    if not math.isfinite(bpm) or bpm <= 0:
        raise Rejected('invalid_initial_bpm')
    return bpm


def offset_milliseconds(seconds):
    if not re.fullmatch(NUMBER, seconds):
        raise Rejected('invalid_offset')
    try:
        with localcontext() as context:
            context.prec = max(context.prec, len(seconds) + 3)
            millis = Decimal(seconds).scaleb(3).to_integral_value(rounding=ROUND_HALF_UP)
        if abs(millis) <= MAX_SAFE_INT:
            return int(millis)
    except DecimalException:
        pass
    raise Rejected('invalid_offset')


def canonical_payload(record):
    raw = record.get('simai')
    if not isinstance(raw, str):
        raise Rejected('invalid_simai')
    simai = '\n'.join(line.split('||', 1)[0].rstrip()
                      for line in raw.replace('\r\n', '\n').replace('\r', '\n').split('\n')).strip()
    if any(unicodedata.category(char) in ('Cc', 'Cs') and char not in '\n\t' for char in simai):
        raise Rejected('invalid_simai')
    initial = INITIAL.match(simai)
    if not initial:
        raise Rejected('missing_initial_bpm')
    bpm = positive_bpm(initial[1])
    if 'initialBpm' in record:
        supplied = record['initialBpm']
        if type(supplied) not in (int, float) or positive_bpm(supplied) != bpm:
            raise Rejected('invalid_or_conflicting_initial_bpm')
    elif 'first' not in record:
        raise Rejected('missing_initial_bpm')

    end = END.search(simai, initial.end())
    body = simai[initial.end():end.start()] if end else ''
    stack = []
    closing_delimiters = {')': '(', ']': '[', '}': '{'}
    for char in body:
        if char in '([{':
            stack.append(char)
        elif char in closing_delimiters:
            if not stack or stack.pop() != closing_delimiters[char]:
                raise Rejected('invalid_simai_structure')
    if not end or not GRID.match(body.lstrip()) or stack or '&' in body:
        raise Rejected('invalid_simai_structure')

    offset = (offset_milliseconds(record['first']) if 'first' in record
              else record.get('offsetMs'))
    if type(offset) is not int or abs(offset) > MAX_SAFE_INT:
        raise Rejected('invalid_offset')
    payload = {'simai': simai, 'initialBpm': bpm, 'offsetMs': offset}
    return payload, hashlib.sha256(encode_json(payload)).hexdigest()


def maidata(text):
    text = text.replace('\r\n', '\n').replace('\r', '\n')
    fields = {}
    headers = list(FIELD.finditer(text))
    names = {header[1].lower() for header in headers}
    if not names.intersection(('inote_4', 'inote_5', 'inote_6')):
        if names.intersection(('inote_2', 'inote_3')):
            return []
        raise Rejected('no_supported_inote')
    for index, header in enumerate(headers):
        name = header[1].lower()
        if name in IGNORED_MAIDATA_FIELDS:
            continue
        if name in fields:
            raise Rejected('duplicate_maidata_field')
        if INOTE.fullmatch(name):
            end = headers[index + 1].start() if index + 1 < len(headers) else len(text)
            fields[name] = text[header.start(2):end]
        else:
            fields[name] = header[2].strip()

    records = []
    for number, difficulty in enumerate(DIFFICULTIES[2:], 4):
        name = f'inote_{number}'
        if name not in fields:
            continue
        record = {'simai': fields[name], 'first': fields.get('first', ''),
                  'difficulty': difficulty}
        for field in ('title', 'artist'):
            if field in fields:
                record[field] = fields[field]
        chart_type = fields.get(f'type_{number}', fields.get('type'))
        if chart_type is not None:
            record['type'] = chart_type
        if f'sheetid_{number}' in fields:
            record['sheetId'] = fields[f'sheetid_{number}']
        records.append((name, record))
    return records


def input_paths(root, catalog_path):
    def fail(error):
        raise error

    for directory, dirs, files in os.walk(root, followlinks=False, onerror=fail):
        base = Path(directory)
        dirs[:] = sorted(name for name in dirs if (base / name).resolve() == base / name
                         and not (base / name).is_symlink())
        for name in sorted(files):
            path = base / name
            if (name.lower() == 'maidata.txt' or path.suffix.lower() == '.json') and path != catalog_path:
                yield path


def collect(root, catalog, catalog_path):
    issues, groups = [], defaultdict(list)
    counts = dict.fromkeys(('files', 'records', 'rejectedFiles', 'rejectedRecords',
                            'identicalDuplicates', 'conflictingSheets', 'blockedRecords'), 0)

    def issue(source, reason, sheet_id=None):
        item = {**source, 'reason': reason}
        if sheet_id is not None:
            item['sheetId'] = sheet_id
        issues.append(item)

    for path in input_paths(root, catalog_path):
        counts['files'] += 1
        source = {'file': path.relative_to(root).as_posix()}
        is_json = path.suffix.lower() == '.json'
        try:
            if path.is_symlink() or path.resolve() != path or not path.is_file():
                raise Rejected('non_regular_input')
            text = path.read_text(encoding='utf-8-sig')
            if path.name.lower() == 'maidata.txt':
                records = maidata(text)
            else:
                value = decode_json(text)
                values = value if isinstance(value, list) else [value]
                if not values:
                    raise Rejected('empty_json_input')
                records = list(enumerate(values, 1))
        except Rejected as error:
            counts['rejectedFiles'] += 1
            issue(source, str(error))
            continue
        except (OSError, ValueError, RecursionError):
            counts['rejectedFiles'] += 1
            issue(source, 'unreadable_or_invalid_input')
            continue

        for label, record in records:
            claimed_id = record.get('sheetId') if isinstance(record, dict) else None
            catalog_key = catalog[0].get(claimed_id) if isinstance(claimed_id, str) else None
            if is_json and isinstance(record, dict) and (
                    metadata('difficulty', record.get('difficulty')) in IGNORED_DIFFICULTIES
                    or (catalog_key is not None and catalog_key[-1] in IGNORED_DIFFICULTIES)):
                continue
            counts['records'] += 1
            location = {**source, 'record': label}
            sheet_id = None
            try:
                if not isinstance(record, dict):
                    raise Rejected('invalid_record')
                if catalog_key is not None:
                    sheet_id = claimed_id
                sheet_id = identify(record, catalog)
                if is_json and 'first' in record:
                    raise Rejected('use_offset_ms_in_json')
                payload, checksum = canonical_payload(record)
            except Rejected as error:
                counts['rejectedRecords'] += 1
                issue(location, str(error), sheet_id)
                if sheet_id is not None:
                    groups[sheet_id].append((location, None, None))
            else:
                groups[sheet_id].append((location, payload, checksum))

    accepted = {}
    for sheet_id, entries in sorted(groups.items()):
        valid = [entry for entry in entries if entry[2] is not None]
        conflict = len({checksum for _, _, checksum in valid}) > 1
        if conflict or len(entries) != len(valid):
            counts['conflictingSheets'] += int(conflict)
            counts['blockedRecords'] += len(valid)
            for location, _, _ in valid:
                issue(location, 'conflicting_duplicates' if conflict else 'invalid_duplicate', sheet_id)
        else:
            _, payload, checksum = valid[0]
            accepted[sheet_id] = (payload, checksum)
            counts['identicalDuplicates'] += len(valid) - 1
    issues.sort(key=lambda item: (item['file'], str(item.get('record', '')), item['reason']))
    return accepted, issues, counts


def stage(path, accepted, counts, eligible_ids):
    path.parent.mkdir(parents=True, exist_ok=True)
    now = datetime.now(timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')
    counts.update(inserted=0, updated=0, unchanged=0)
    with closing(sqlite3.connect(path)) as db:
        if not db.execute('SELECT 1 FROM sqlite_master WHERE name = ?', ('preview_state',)).fetchone():
            db.executescript('BEGIN IMMEDIATE;\n' + MIGRATION.read_text(encoding='utf-8') + '\nCOMMIT;')
        with db:
            db.execute('BEGIN IMMEDIATE')
            # Legacy state exported every active sheet, so its initial hidden set is empty.
            db.execute('CREATE TABLE IF NOT EXISTS pipeline_hidden_sheets (sheet_id TEXT PRIMARY KEY)')
            for sheet_id, (payload, checksum) in accepted.items():
                old = db.execute('SELECT checksum, active FROM chart_previews WHERE sheet_id = ?',
                                 (sheet_id,)).fetchone()
                if old == (checksum, 1):
                    counts['unchanged'] += 1
                    continue
                db.execute('''INSERT INTO chart_previews
                    (sheet_id, simai, initial_bpm, offset_ms, checksum, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(sheet_id) DO UPDATE SET simai=excluded.simai,
                      initial_bpm=excluded.initial_bpm, offset_ms=excluded.offset_ms,
                      checksum=excluded.checksum, updated_at=excluded.updated_at, active=1''',
                           (sheet_id, payload['simai'], payload['initialBpm'], payload['offsetMs'], checksum, now))
                counts['updated' if old else 'inserted'] += 1
            charts = {}
            hidden = set()
            latest = (0, None)
            for sheet_id, simai, bpm, offset, checksum, version, updated in db.execute('''
                SELECT p.sheet_id, p.simai, p.initial_bpm, p.offset_ms, p.checksum,
                       v.version, p.updated_at
                FROM active_preview_versions v JOIN chart_previews p USING (sheet_id)
                ORDER BY p.sheet_id'''):
                if sheet_id not in eligible_ids:
                    hidden.add(sheet_id)
                    continue
                charts[sheet_id] = dict(sheetId=sheet_id, simai=simai, initialBpm=bpm, offsetMs=offset,
                                        checksum=checksum, version=version, updatedAt=updated)
                if version > latest[0]:
                    latest = (version, updated)
            previous_hidden = {sheet_id for sheet_id, in db.execute('SELECT sheet_id FROM pipeline_hidden_sheets')}
            if hidden != previous_hidden:
                # Visibility changes invalidate the manifest without touching chart payloads or versions.
                db.execute('UPDATE preview_state SET revision = revision + 1 WHERE id = 1')
                db.execute('DELETE FROM pipeline_hidden_sheets')
                db.executemany('INSERT INTO pipeline_hidden_sheets VALUES (?)',
                               ((sheet_id,) for sheet_id in hidden))
            revision, = db.execute('SELECT revision FROM preview_state WHERE id = 1').fetchone()
    counts['acceptedSheets'] = len(accepted)
    counts['retainedSheets'] = len(charts.keys() - accepted.keys())
    counts['totalCharts'] = len(charts)
    return dict(schemaVersion=1, revision=revision, updatedAt=latest[1], totalCharts=len(charts), charts=charts)


def publish(output, snapshot, issues, counts):
    data = encode_json(snapshot) + b'\n'
    manifest = {'revision': snapshot['revision'],
                'charts': {key: item['version'] for key, item in snapshot['charts'].items()}}
    files = {'previews.json': data, 'previews.json.gz': gzip.compress(data, mtime=0),
             'unmatched.json': encode_json(issues) + b'\n',
             'manifest.json': encode_json(manifest) + b'\n'}
    report = dict(revision=snapshot['revision'], counts=counts,
                  bytes={name: len(body) for name, body in files.items()})
    # The report contains its own byte size; repeat if adding a digit changes it.
    report['bytes']['report.json'] = 0
    while True:
        body = encode_json(report) + b'\n'
        if report['bytes']['report.json'] == len(body):
            files['report.json'] = body
            break
        report['bytes']['report.json'] = len(body)

    output.mkdir(parents=True, exist_ok=True)
    pending = {}
    try:
        for name, body in files.items():
            with tempfile.NamedTemporaryFile(dir=output, prefix='.preview-', delete=False) as temp:
                pending[name] = Path(temp.name)
                temp.write(body)
                temp.flush()
                os.fsync(temp.fileno())
        for name in sorted(OUTPUTS - {'manifest.json'}) + ['manifest.json']:
            pending[name].replace(output / name)
    finally:
        for path in pending.values():
            path.unlink(missing_ok=True)
    return report


def run(inputs, catalog_path, state, output):
    inputs, state, output = (path.resolve() for path in (inputs, state, output))
    catalog_path = catalog_path.resolve() if catalog_path is not None else None
    if not inputs.is_dir():
        raise ValueError('Input directory does not exist')
    if (output.is_relative_to(inputs) or inputs.is_relative_to(output)
            or state.is_relative_to(inputs) or state.is_relative_to(output)
            or (catalog_path is not None and (catalog_path == state or catalog_path.is_relative_to(output)))):
        raise ValueError('Input, output, SQLite state and catalog paths must not overlap writes')
    if output.exists() and (not output.is_dir() or any(
            item.name not in OUTPUTS or item.is_symlink() or not item.is_file() for item in output.iterdir())):
        raise ValueError('Output must be dedicated to the five preview artifacts')
    catalog = load_catalog(catalog_path)
    accepted, issues, counts = collect(inputs, catalog, catalog_path)
    eligible_ids = {sheet_id for sheet_id, key in catalog[0].items() if key[-1] in PREVIEW_DIFFICULTIES}
    snapshot = stage(state, accepted, counts, eligible_ids)
    return publish(output, snapshot, issues, counts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--input', type=Path, default=ROOT / 'input')
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--catalog', type=Path, help='Local dxdata JSON metadata snapshot')
    source.add_argument('--fetch-catalog', action='store_true', help=f'GET only {CATALOG_URL}')
    parser.add_argument('--state', type=Path, default=ROOT / 'state/previews.sqlite')
    parser.add_argument('--output', type=Path, default=ROOT / 'output')
    args = parser.parse_args()
    try:
        report = run(args.input, args.catalog, args.state, args.output)
    except (OSError, ValueError, sqlite3.Error, RecursionError) as error:
        print(f'Pipeline failed: {error}', file=sys.stderr)
        return 1
    print(encode_json(report).decode('ascii'))
    return 0


if __name__ == '__main__':
    sys.exit(main())