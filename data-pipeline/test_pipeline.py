from contextlib import closing, redirect_stderr, redirect_stdout
import gzip
import hashlib
import io
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

import pipeline


DX = 'dsht_2222222222'
STD = 'dsht_3333333333'
MASTER = 'dsht_4444444444'
BASIC = 'dsht_5555555555'
ADVANCED = 'dsht_6666666666'
REMASTER = 'dsht_7777777777'
DEMO = pipeline.ROOT / 'demo'


def example(**changes):
    return {'sheetId': DX, 'initialBpm': 120, 'offsetMs': -2, 'simai': '(120){4},,,E', **changes}


class PipelineTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.inputs = self.root / 'input'
        self.inputs.mkdir()
        self.state = self.root / 'state' / 'previews.sqlite'
        self.output = self.root / 'output'
        self.catalog = DEMO / 'dxdata.json'

    def write_records(self, name, records):
        (self.inputs / name).write_text(json.dumps(records), encoding='utf-8')

    def build(self, inputs=None):
        return pipeline.run(inputs or self.inputs, self.catalog, self.state, self.output)

    def read(self, name):
        return json.loads((self.output / name).read_bytes())

    def set_catalog_difficulty(self, sheet_id, difficulty):
        root = json.loads(self.catalog.read_bytes())
        sheets = root['songs'][0]['sheets']
        sheets[:] = [sheet for sheet in sheets if sheet['id'] != sheet_id]
        if difficulty is not None:
            sheets.append(dict(id=sheet_id, type='dx', difficulty=difficulty))
        self.catalog = self.root / 'dxdata.json'
        self.catalog.write_text(json.dumps(root), encoding='utf-8')

    def test_demo_exports_and_manifest_last(self):
        replaced = []
        replace = Path.replace

        def record(path, target):
            replaced.append(target.name)
            return replace(path, target)

        with patch.object(Path, 'replace', record):
            report = self.build(DEMO / 'input')
        self.assertEqual(replaced[-1], 'manifest.json')
        self.assertEqual({p.name for p in self.output.iterdir()}, pipeline.OUTPUTS)
        self.assertEqual(report, self.read('report.json'))
        self.assertEqual(report['counts']['inserted'], 3)
        self.assertEqual(report['counts']['records'], 4)
        previews = self.read('previews.json')
        self.assertEqual((previews['schemaVersion'], previews['totalCharts']), (1, 3))
        self.assertEqual(list(previews['charts']), [DX, STD, MASTER])
        self.assertEqual(previews['charts'][DX]['offsetMs'], -126)
        self.assertEqual(previews['charts'][MASTER]['initialBpm'], 180)
        self.assertEqual(self.read('manifest.json'), {'revision': 3, 'charts': {DX: 1, STD: 2, MASTER: 3}})
        self.assertEqual(self.read('unmatched.json')[0]['reason'], 'missing_metadata')
        self.assertEqual(gzip.decompress((self.output / 'previews.json.gz').read_bytes()),
                         (self.output / 'previews.json').read_bytes())
        for name, size in report['bytes'].items():
            self.assertEqual((self.output / name).stat().st_size, size)
        self.assertEqual(set(report['bytes']), pipeline.OUTPUTS)

    def test_ignores_lower_difficulties_before_mapping_or_validation(self):
        self.set_catalog_difficulty(REMASTER, 'remaster')
        lower_only = self.inputs / 'lower'
        lower_only.mkdir()
        (lower_only / 'maidata.txt').write_text(
            '&inote_2=invalid\n&inote_2=duplicate\n&inote_3=invalid\n', encoding='utf-8')
        (self.inputs / 'maidata.txt').write_text(
            f'&first=0\n&inote_6=(120){{4}},E\n&sheetId_6={REMASTER}\n'
            '&inote_3=invalid\n&inote_3=duplicate\n&sheetId_3=invalid\n', encoding='utf-8')
        self.write_records('a.json', [dict(sheetId=BASIC), dict(sheetId=ADVANCED),
                                      dict(difficulty='BAS'), dict(difficulty='advanced'),
                                      dict(sheetId=DX, difficulty='ADV'), example()])
        counts = self.build()['counts']
        self.assertEqual((counts['files'], counts['records'], counts['acceptedSheets']), (3, 2, 2))
        self.assertEqual((counts['rejectedFiles'], counts['rejectedRecords'], counts['blockedRecords']),
                         (0, 0, 0))
        self.assertEqual(self.read('unmatched.json'), [])
        self.assertEqual(set(self.read('manifest.json')['charts']), {DX, REMASTER})
        with closing(sqlite3.connect(self.state)) as db:
            self.assertEqual({row[0] for row in db.execute('SELECT sheet_id FROM chart_previews')},
                             {DX, REMASTER})

    def test_legacy_rows_are_preserved_and_visibility_changes_bump_revision(self):
        self.write_records('a.json', example())
        self.build()
        with closing(sqlite3.connect(self.state)) as db, db:
            db.execute('DROP TABLE pipeline_hidden_sheets')
            db.execute('''INSERT INTO chart_previews
                (sheet_id, simai, initial_bpm, offset_ms, checksum, updated_at)
                VALUES (?, '(90){4},E', 90, 0, 'legacy-checksum', 'legacy-timestamp')''', (BASIC,))
            legacy_row = db.execute('SELECT * FROM chart_previews WHERE sheet_id = ?', (BASIC,)).fetchone()
        (self.inputs / 'a.json').unlink()
        counts = self.build()['counts']
        self.assertEqual((counts['acceptedSheets'], counts['retainedSheets'], counts['totalCharts']), (0, 1, 1))
        self.assertEqual(self.read('manifest.json'), {'revision': 3, 'charts': {DX: 1}})
        previews = self.read('previews.json')
        self.assertEqual(previews['updatedAt'], previews['charts'][DX]['updatedAt'])
        self.assertEqual(previews['totalCharts'], 1)
        self.assertNotIn(BASIC, previews['charts'])
        self.assertEqual(gzip.decompress((self.output / 'previews.json.gz').read_bytes()),
                         (self.output / 'previews.json').read_bytes())
        self.assertEqual(self.build()['revision'], 3)

        with closing(sqlite3.connect(self.state)) as db:
            self.assertEqual(db.execute('SELECT * FROM chart_previews WHERE sheet_id = ?', (BASIC,)).fetchone(),
                             legacy_row)
        self.set_catalog_difficulty(DX, 'advanced')
        self.assertEqual(self.build()['counts']['retainedSheets'], 0)
        self.assertEqual(self.read('manifest.json'), {'revision': 4, 'charts': {}})
        self.assertIsNone(self.read('previews.json')['updatedAt'])
        self.set_catalog_difficulty(DX, 'expert')
        self.assertEqual(self.build()['counts']['retainedSheets'], 1)
        self.assertEqual(self.read('manifest.json'), {'revision': 5, 'charts': {DX: 1}})
        self.set_catalog_difficulty(DX, None)
        self.assertEqual(self.build()['counts']['totalCharts'], 0)
        self.assertEqual(self.read('manifest.json'), {'revision': 6, 'charts': {}})

    def test_publish_failure_leaves_manifest_and_rerun_repairs(self):
        self.write_records('a.json', example())
        self.build()
        self.write_records('a.json', example(offsetMs=7))
        replace = Path.replace

        def interrupt(path, target):
            if target.name == 'manifest.json':
                raise OSError('test interrupted publish')
            return replace(path, target)

        with patch.object(Path, 'replace', interrupt), self.assertRaises(OSError):
            self.build()
        self.assertEqual(self.read('manifest.json')['revision'], 1)
        self.assertEqual({p.name for p in self.output.iterdir()}, pipeline.OUTPUTS)
        self.assertEqual(self.build()['counts']['unchanged'], 1)
        self.assertEqual(self.read('manifest.json'), {'revision': 2, 'charts': {DX: 2}})

    def test_incremental_and_canonical_checksum(self):
        self.write_records('a.json', [example(), example(sheetId=STD)])
        self.build()
        initial = self.read('previews.json')
        initial_gzip = (self.output / 'previews.json.gz').read_bytes()
        chart = initial['charts'][DX]
        payload = b'{"initialBpm":120.0,"offsetMs":-2,"simai":"(120){4},,,E"}'
        self.assertEqual(chart['checksum'], hashlib.sha256(payload).hexdigest())
        self.write_records('a.json', example(initialBpm=120.0, simai='(120){4},,,E  || comment\r\n'))
        counts = self.build()['counts']
        self.assertEqual((counts['unchanged'], counts['retainedSheets']), (1, 1))
        self.assertEqual(self.read('previews.json'), initial)
        self.assertEqual((self.output / 'previews.json.gz').read_bytes(), initial_gzip)
        self.write_records('a.json', example(offsetMs=6))
        self.assertEqual(self.build()['counts']['updated'], 1)
        self.assertEqual(self.read('manifest.json'), {'revision': 3, 'charts': {DX: 3, STD: 2}})
        self.assertEqual(self.read('previews.json')['charts'][STD], initial['charts'][STD])

    def test_rejects_duplicates_without_changing_valid_state(self):
        self.write_records('a.json', [example(), example()])
        self.assertEqual(self.build()['counts']['identicalDuplicates'], 1)
        original = self.read('previews.json')
        cases = [([example(offsetMs=3), example(offsetMs=4)], ['conflicting_duplicates'] * 2),
                 ([example(offsetMs=3), example(initialBpm=0)],
                  ['invalid_duplicate', 'invalid_initial_bpm']),
                 ([example(offsetMs=3), example(type='std')],
                  ['invalid_duplicate', 'sheet_id_metadata_conflict'])]
        for inputs, reasons in cases:
            with self.subTest(reasons=reasons):
                self.write_records('a.json', inputs)
                self.assertEqual(self.build()['counts']['updated'], 0)
                self.assertEqual([r['reason'] for r in self.read('unmatched.json')], reasons)
                self.assertEqual(self.read('previews.json'), original)

    def test_metadata_normalization_and_ambiguity(self):
        record = example(title='  ＦＩＸＴＵＲＥ ALPHA ', artist='fixture LAB', type='ＤＸ', difficulty='EXP')
        del record['sheetId']
        ambiguous_id = REMASTER
        root = json.loads(self.catalog.read_bytes())
        root['songs'][0]['sheets'].append(dict(id=ambiguous_id, type='dx', difficulty='expert'))
        self.catalog = self.root / 'dxdata.json'
        self.catalog.write_text(json.dumps(root), encoding='utf-8')
        self.write_records('a.json', [record, {**record, 'sheetId': DX}, {**record, 'type': 'std'},
                                      {**record, 'type': 'std', 'title': 'Unknown'},
                                      example(sheetId='dsht_8888888888')])
        self.build()
        self.assertEqual(set(self.read('manifest.json')['charts']), {DX, STD})
        self.assertEqual([r['reason'] for r in self.read('unmatched.json')],
                         ['ambiguous_metadata', 'unknown_metadata', 'unknown_sheet_id'])

    def test_initial_bpm_offsets_and_structure(self):
        payload, _ = pipeline.canonical_payload(example(simai='(120){4},(135){2},E'))
        self.assertEqual(payload['initialBpm'], 120)
        cases = [example(simai='{4},(120){2},E'), example(initialBpm=135, simai='(120){4},(135){2},E'),
                 example(initialBpm=True), example(initialBpm=float('inf')), example(simai='(0){4},E'),
                 example(simai='(120){4},,'), example(simai='(120){4},[,E'), example(simai=''),
                 example(offsetMs=True), example(offsetMs=2.0), example(offsetMs=2**53)]
        for item in cases:
            with self.subTest(item=item), self.assertRaises(pipeline.Rejected):
                pipeline.canonical_payload(item)
        self.assertEqual(pipeline.offset_milliseconds('+0.0005'), 1)
        self.assertEqual(pipeline.offset_milliseconds('-0.0005'), -1)
        self.assertEqual(pipeline.offset_milliseconds('0.00049999999999999999999999999999999'), 0)
        with self.assertRaises(pipeline.Rejected):
            pipeline.offset_milliseconds('1e1000000')

    def test_input_errors_and_output_overlap(self):
        (self.inputs / 'bad.json').write_text('{"offsetMs":0,"offsetMs":1}', encoding='utf-8')
        (self.inputs / 'maidata.txt').write_bytes(b'\xff')
        with self.assertRaisesRegex(ValueError, 'overlap'):
            pipeline.run(self.inputs, self.catalog, self.state, self.inputs / 'out')
        counts = self.build()['counts']
        self.assertEqual((counts['rejectedFiles'], counts['totalCharts']), (2, 0))
        self.assertIsNone(self.read('previews.json')['updatedAt'])

    def test_fetch_uses_only_fixed_metadata_url(self):
        response = io.BytesIO(self.catalog.read_bytes())
        with patch('pipeline.build_opener') as opener:
            opener.return_value.open.return_value = response
            by_id, _ = pipeline.load_catalog(None)
        self.assertIn(DX, by_id)
        self.assertIs(opener.call_args.args[0], pipeline.NoRedirects)
        request = opener.return_value.open.call_args.args[0]
        self.assertEqual(request.full_url, pipeline.CATALOG_URL)
        self.assertEqual(request.get_method(), 'GET')

    def test_cli_exit_codes(self):
        with patch('sys.argv', ['pipeline.py', '--input', str(self.inputs), '--catalog', str(self.catalog),
                                '--state', str(self.state), '--output', str(self.output)]):
            with redirect_stdout(io.StringIO()):
                self.assertEqual(pipeline.main(), 0)
            (self.output / 'other.txt').touch()
            with redirect_stderr(io.StringIO()) as error:
                self.assertEqual(pipeline.main(), 1)
            self.assertIn('dedicated', error.getvalue())


if __name__ == '__main__':
    unittest.main()