import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

Database openCatalogDatabase(String path) {
  final db = sqlite3.open(path);
  try {
    db.execute('PRAGMA busy_timeout = 5000');
    db.execute('PRAGMA foreign_keys = ON');
    final version = _schemaVersion(db);
    if (version < 2) {
      if (version == 0) db.execute('PRAGMA journal_mode = WAL');
      _transaction(db, () {
        switch (_schemaVersion(db)) {
          case 0:
            db.execute(_schema);
            db.execute(_variantsTable);
            db.execute(_variantIndexes);
          case 1:
            _migrateChartDetails(db);
          case 2:
          case 3:
            return;
          default:
            throw StateError('Unsupported catalog schema version');
        }
        db.execute('PRAGMA user_version = 2');
      });
    } else if (version != 2 && version != 3) {
      throw StateError('Unsupported catalog schema version: $version');
    }
    return db;
  } catch (_) {
    db.close();
    rethrow;
  }
}

int _schemaVersion(Database db) =>
    db.select('PRAGMA user_version').single.values.single as int;

void _migrateChartDetails(Database db) {
  db.execute('''
    ALTER TABLE songs ADD COLUMN category TEXT;
    ALTER TABLE songs ADD COLUMN bpm REAL;
    ALTER TABLE songs ADD COLUMN is_locked INTEGER CHECK (is_locked IN (0, 1));
    ALTER TABLE charts ADD COLUMN server_ids TEXT;
    ALTER TABLE chart_variants RENAME TO legacy_chart_variants;
  ''');
  db.execute(_variantsTable);
  db.execute('''
    INSERT INTO chart_variants SELECT * FROM legacy_chart_variants;
    DROP TABLE legacy_chart_variants;
    -- Keep the snapshot marker but require a full import to restore the validator.
    UPDATE catalog_meta SET etag = NULL WHERE id = 1;
  ''');
  db.execute(_variantIndexes);
}

void _transaction(Database db, void Function() run) {
  db.execute('BEGIN IMMEDIATE');
  try {
    run();
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}

const _schema = '''
CREATE TABLE catalog_meta (
  id INTEGER PRIMARY KEY CHECK (id = 1), etag TEXT
);
-- Keep favorites independent of snapshots, including temporarily missing songs.
CREATE TABLE favorites (song_id TEXT PRIMARY KEY) WITHOUT ROWID;
CREATE TABLE songs (
  id TEXT PRIMARY KEY, title TEXT NOT NULL, artist TEXT NOT NULL,
  image_name TEXT, title_search TEXT NOT NULL, artist_search TEXT NOT NULL,
  category TEXT, bpm REAL, is_locked INTEGER CHECK (is_locked IN (0, 1))
);
CREATE TABLE aliases (
  song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
  name TEXT NOT NULL, PRIMARY KEY (song_id, name)
) WITHOUT ROWID;
CREATE TABLE charts (
  id TEXT PRIMARY KEY, song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
  type TEXT NOT NULL, difficulty TEXT NOT NULL, note_designer TEXT, comment TEXT,
  tap INTEGER, hold INTEGER, slide INTEGER, touch INTEGER, break_notes INTEGER,
  total INTEGER, server_ids TEXT
);
CREATE INDEX charts_song ON charts(song_id);
CREATE TABLE versions (name TEXT PRIMARY KEY, release_date TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE tags (
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, description TEXT, group_name TEXT NOT NULL
);
CREATE TABLE chart_tags (
  chart_id TEXT NOT NULL REFERENCES charts(id) ON DELETE CASCADE,
  tag_id INTEGER NOT NULL REFERENCES tags(id), PRIMARY KEY (chart_id, tag_id)
) WITHOUT ROWID;
CREATE INDEX chart_tags_tag ON chart_tags(tag_id, chart_id);
''';

// Materialize effective regional values so range and equality filters stay indexed.
const _variantsTable = '''
CREATE TABLE chart_variants (
  server TEXT NOT NULL, chart_id TEXT NOT NULL REFERENCES charts(id) ON DELETE CASCADE,
  type TEXT NOT NULL, difficulty TEXT NOT NULL, level TEXT NOT NULL,
  internal_level REAL, version TEXT NOT NULL,
  PRIMARY KEY (server, chart_id)
) WITHOUT ROWID;
''';

const _variantIndexes = '''
CREATE INDEX variants_chart ON chart_variants(chart_id);
CREATE INDEX variants_internal ON chart_variants(server, internal_level);
CREATE INDEX variants_level ON chart_variants(server, level);
CREATE INDEX variants_version ON chart_variants(server, version);
CREATE INDEX variants_difficulty ON chart_variants(server, difficulty, type, internal_level);
CREATE INDEX variants_type ON chart_variants(server, type, internal_level);
''';

typedef CatalogImport = ({String path, List<int> bytes, String? etag});

/// Entry point for a worker isolate; readers keep their previous WAL snapshot.
void importCatalog(CatalogImport request) {
  final root = _object(jsonDecode(utf8.decode(request.bytes)));
  final songs = _list(root['songs']);
  if (root['schemaVersion'] != 1 || songs.isEmpty) {
    throw const FormatException('Unsupported or empty dxdata snapshot');
  }

  final db = openCatalogDatabase(request.path);
  try {
    _transaction(db, () => _replaceCatalog(db, root, songs, request.etag));
  } finally {
    db.close();
  }
}

typedef FavoriteWrite = ({String path, String songId, bool favorite});

void writeCatalogFavorite(FavoriteWrite request) {
  final db = openCatalogDatabase(request.path);
  try {
    db.execute(
      request.favorite
          ? 'INSERT OR IGNORE INTO favorites VALUES (?)'
          : 'DELETE FROM favorites WHERE song_id = ?',
      [request.songId],
    );
  } finally {
    db.close();
  }
}

void _replaceCatalog(
  Database db,
  Map<String, dynamic> root,
  List<dynamic> songs,
  String? etag,
) {
  db.execute('DELETE FROM songs; DELETE FROM tags; DELETE FROM versions;');
  final batch = <PreparedStatement>[];
  PreparedStatement insert(String sql) {
    final statement = db.prepare(sql);
    batch.add(statement);
    return statement;
  }

  try {
    final songInsert = insert('INSERT INTO songs VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)');
    final chartInsert = insert('INSERT INTO charts VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)');
    final variantInsert = insert('INSERT INTO chart_variants VALUES (?, ?, ?, ?, ?, ?, ?)');
    final aliasInsert = insert('INSERT INTO aliases VALUES (?, ?) ON CONFLICT DO NOTHING');
    final versionInsert = insert('INSERT INTO versions VALUES (?, ?)');
    final tagInsert = insert('INSERT INTO tags VALUES (?, ?, ?, ?)');
    final chartTagInsert = insert('INSERT INTO chart_tags VALUES (?, ?) ON CONFLICT DO NOTHING');
    final groups = <int, String>{};
    for (final value in _list(root['tagGroups'])) {
      final group = _object(value);
      groups[_integer(group['id'])] = _string(_object(group['localized_name'])['en']);
    }
    for (final value in _list(root['tags'])) {
      final tag = _object(value);
      tagInsert.execute([
        _integer(tag['id']),
        _string(_object(tag['localized_name'])['en']),
        _optionalString(_optionalObject(tag['localized_description'])['en']),
        _string(groups[_integer(tag['group_id'])]),
      ]);
    }
    for (final value in _list(root['versions'])) {
      final version = _object(value);
      versionInsert.execute([
        _string(version['version']),
        _string(version['releaseDate']),
      ]);
    }

    final chartKeys = <String, ({String songId, String type, String difficulty})>{};
    var regularChartCount = 0;
    for (final value in songs) {
      final song = _object(value);
      final id = _string(song['id']);
      final title = _string(song['title']);
      final artist = _string(song['artist']);
      songInsert.execute([
        id, title, artist, _optionalString(song['imageName']),
        title.toLowerCase(), artist.toLowerCase(),
        _optionalString(song['category']), _optionalNumber(song['bpm']),
        _optionalBoolInt(song['isLocked']),
      ]);
      for (final value in _list(song['sheets'])) {
        final chart = _object(value);
        final chartId = _string(chart['id']);
        final type = _string(chart['type']);
        final difficulty = _string(chart['difficulty']);
        if (chartKeys.containsKey(chartId)) {
          throw FormatException('Duplicate chart: $chartId');
        }
        chartKeys[chartId] = (songId: id, type: type, difficulty: difficulty);
        if (type != 'dx' && type != 'std') continue;
        regularChartCount++;
        if (!const {'basic', 'advanced', 'expert', 'master', 'remaster'}.contains(difficulty)) {
          throw FormatException('Unknown difficulty: $difficulty');
        }
        final notes = _object(chart['noteCounts']);
        final rawServerIds = chart['serverIds'];
        final serverIds = rawServerIds == null
          ? null
          : _list(rawServerIds).map(_string).toList();
        chartInsert.execute([
          chartId, id, type, difficulty, _optionalString(chart['noteDesigner']),
          _optionalString(chart['comment']),
          for (final key in const ['tap', 'hold', 'slide', 'touch', 'break', 'total'])
            if (notes[key] == null) null else _integer(notes[key]),
          if (serverIds == null) null else jsonEncode(serverIds),
        ]);
        final level = _string(chart['level']);
        final internalLevel = _optionalNumber(chart['internalLevelValue']);
        final version = _string(chart['version']);
        variantInsert.execute(['all', chartId, type, difficulty, level, internalLevel, version]);
        final overrides = _optionalObject(chart['serverOverrides']);
        for (final server in serverIds ?? const <String>[]) {
          if (server != 'intl' && server != 'jp' && server != 'cn') continue;
          final override = _optionalObject(overrides[server]);
          variantInsert.execute([
            server, chartId, type, difficulty,
            _string(override['level'] ?? level),
            _optionalNumber(override['levelValue'] ?? internalLevel),
            _string(override['version'] ?? version),
          ]);
        }
      }
    }
    if (regularChartCount == 0) {
      throw const FormatException('dxdata snapshot contains no DX or Standard charts');
    }
    for (final value in _list(root['aliases'])) {
      final alias = _object(value);
      aliasInsert.execute([_string(alias['song_id']), _string(alias['name']).toLowerCase()]);
    }
    for (final value in _list(root['tagSongs'])) {
      final link = _object(value);
      final chartId = _string(link['sheet_id']);
      final type = _string(link['sheet_type']);
      final key = (
        songId: _string(link['song_id']),
        type: type,
        difficulty: _string(link['sheet_difficulty']),
      );
      if (chartKeys[chartId] != key) {
        throw const FormatException('Tag references an unknown chart');
      }
      if (type == 'dx' || type == 'std') {
        chartTagInsert.execute([chartId, _integer(link['tag_id'])]);
      }
    }
    // The dashboard's v3 freshness timestamp only applies to the same ETag.
    final checkedUpdate = _schemaVersion(db) == 3
        ? ', last_checked = CASE WHEN catalog_meta.etag = excluded.etag '
          'THEN catalog_meta.last_checked END'
        : '';
    db.execute('''
      INSERT INTO catalog_meta (id, etag) VALUES (1, ?)
      ON CONFLICT (id) DO UPDATE SET etag = excluded.etag$checkedUpdate
    ''', [etag]);
  } finally {
    for (final statement in batch.reversed) {
      statement.close();
    }
  }
}

Map<String, dynamic> _object(Object? value) => value is Map<String, dynamic>
    ? value
    : throw const FormatException('Expected a dxdata object');

Map<String, dynamic> _optionalObject(Object? value) =>
  value == null ? const {} : _object(value);

List<dynamic> _list(Object? value) => value is List<dynamic>
    ? value
    : throw const FormatException('Expected a dxdata array');

String _string(Object? value) => value is String
    ? value
    : throw const FormatException('Expected a dxdata string');

String? _optionalString(Object? value) => value == null ? null : _string(value);

int _integer(Object? value) => value is int
    ? value
    : throw const FormatException('Expected a dxdata integer');

double _number(Object? value) => value is num && value.isFinite
    ? value.toDouble()
    : throw const FormatException('Expected a finite dxdata number');

double? _optionalNumber(Object? value) => value == null ? null : _number(value);

int? _optionalBoolInt(Object? value) => switch (value) {
  null => null,
  true => 1,
  false => 0,
  _ => throw const FormatException('Expected a dxdata boolean'),
};