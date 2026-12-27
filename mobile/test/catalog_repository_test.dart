import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:soteria_dx/data/repositories/catalog_repository.dart';
import 'package:soteria_dx/domain/models/catalog.dart';
import 'package:sqlite3/sqlite3.dart';

const _etag = 'W/"fixture.gz"';

void main() {
  late Directory directory;
  late String path;
  late CatalogRepository repository;
  late http.Client client;

  Future<void> open(Future<http.Response> Function(http.Request) respond) async {
    client = MockClient(respond);
    repository = await CatalogRepository.open(databasePath: path, client: client);
  }

  Future<void> expectUpdated() async {
    final result = await repository.refresh();
    expect(result.status, CatalogRefreshStatus.updated, reason: '${result.error}');
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('chart-explorer-test-');
    path = p.join(directory.path, 'test.sqlite');
  });

  tearDown(() async {
    await repository.close();
    client.close();
    await directory.delete(recursive: true);
  });

  test('regional availability, overrides, search, options and paging', () async {
    await open((_) async => _snapshot());
    expect(repository.hasSnapshot, isFalse);
    expect(repository.query(), isEmpty);
    expect(repository.options().minInternalLevel, isNull);
    await expectUpdated();

    expect(_ids(repository.query()), ['dx-master', 'dx-remaster']);
    final intl = repository.query(filter: CatalogFilter(
      search: ' ALTERNATE ',
      level: '13+',
      minInternalLevel: 13.8,
      maxInternalLevel: 13.8,
      difficulties: const {ChartDifficulty.master, ChartDifficulty.remaster},
      type: ChartType.dx,
      version: 'Intl release',
      tagIds: [1, 2, 1],
    )).single;
    expect(intl.songId, 'song-a');
    expect(intl.imageName, 'cover-a');
    expect(intl.category, 'POPS & ANIME');
    expect(intl.bpm, 181.5);
    expect(intl.isLocked, isTrue);
    expect(intl.serverIds, ['intl', 'jp', 'cn', 'usa']);
    expect(() => intl.serverIds!.clear(), throwsUnsupportedError);
    expect(intl.notes.breakNotes, 2);
    expect(intl.notes.touch, isNull);
    expect(intl.tags.map((tag) => tag.name), ['Burst', 'Stamina']);
    expect(intl.tags.first.description, 'English description');
    expect(repository.query(filter: CatalogFilter(tagIds: [1, 42])), isEmpty);
    expect(_ids(repository.query(filter: CatalogFilter(search: '\u00e9cl'))), ['dx-master', 'dx-remaster']);
    expect(_ids(repository.query(filter: CatalogFilter(search: 'aRtIsT'))), ['dx-master', 'dx-remaster']);
    expect(repository.query(filter: CatalogFilter(search: '%')), isEmpty);

    final jp = repository.query(filter: CatalogFilter(server: CatalogServer.jp));
    expect(_ids(jp), ['dx-remaster', 'std-expert']);
    expect(jp.first.level, '14');
    expect(jp.first.version, 'Canonical');
    final cn = repository.query(filter: CatalogFilter(server: CatalogServer.cn)).single;
    expect(cn.internalLevel, 14.2);
    expect(cn.version, 'Canonical');
    expect(cn.level, '14');
    final canonical = repository.query(filter: CatalogFilter(
      server: CatalogServer.all, difficulties: const {ChartDifficulty.remaster},
    )).single;
    for (final chart in [jp.first, cn, canonical]) {
      expect(chart.serverIds, intl.serverIds);
      expect(chart.category, intl.category);
      expect(chart.bpm, intl.bpm);
      expect(chart.isLocked, intl.isLocked);
    }
    expect(_ids(repository.query(limit: 1)), ['dx-master']);
    expect(repository.query(limit: 1, offset: 1).single.tags.length, 2);
    final intlOptions = repository.options();
    expect(intlOptions.levels, ['13', '13+']);
    expect(intlOptions.versions, ['Intl release', 'Canonical']);
    expect(intlOptions.types, [ChartType.dx]);
    expect(intlOptions.difficulties, [ChartDifficulty.master, ChartDifficulty.remaster]);
    expect(intlOptions.maxInternalLevel, 13.8);
    expect(intlOptions.tags.map((tag) => tag.id), [1, 2]);
  });

  test('difficulty defaults exclude Basic, while an empty set includes it', () async {
    await open((_) async => _snapshot());
    await expectUpdated();

    final defaults = CatalogFilter(server: CatalogServer.all);
    expect(defaults.difficulties, {
      ChartDifficulty.expert,
      ChartDifficulty.master,
      ChartDifficulty.remaster,
    });
    expect(_ids(repository.query(filter: defaults)), [
      'dx-master', 'dx-remaster', 'std-expert',
    ]);
    final all = CatalogFilter(server: CatalogServer.all, difficulties: const {});
    expect(_ids(repository.query(filter: all)), [
      'dx-master', 'dx-remaster', 'std-expert', 'std-basic-unlisted',
    ]);
    final unlisted = repository.query(filter: all).last;
    expect(unlisted.serverIds, isEmpty);
    expect(unlisted.category, isNull);
    expect(unlisted.bpm, isNull);
    expect(unlisted.isLocked, isFalse);
    expect(unlisted.internalLevel, isNull);
    expect(unlisted.ratingMilestones, isNull);
    expect(repository.query(filter: CatalogFilter(
      server: CatalogServer.all, difficulties: const {}, minInternalLevel: 1,
    )), hasLength(3));
  });

  test('selected difficulties are snapshotted and ORed within other filters', () async {
    await open((_) async => _snapshot());
    await expectUpdated();

    final selected = {ChartDifficulty.basic, ChartDifficulty.master};
    final filter = CatalogFilter(server: CatalogServer.all, difficulties: selected);
    selected.clear();
    expect(
      () => filter.difficulties.add(ChartDifficulty.expert),
      throwsUnsupportedError,
    );
    expect(_ids(repository.query(filter: filter)), ['dx-master', 'std-basic-unlisted']);

    final narrowed = CatalogFilter(
      server: filter.server,
      difficulties: filter.difficulties,
      tagIds: const [1],
    );
    expect(_ids(repository.query(filter: narrowed)), ['dx-master']);
  });

  test('cached reads, exact ETag on reopen, coalescing, and no SQL writes on 304', () async {
    await open((request) async {
      expect(request.url, CatalogRepository.endpoint);
      expect(request.headers['If-None-Match'], isNull);
      return _snapshot();
    });
    await expectUpdated();
    await repository.close();
    client.close();

    final response = Completer<http.Response>();
    var requests = 0;
    await open((request) {
      requests++;
      expect(request.headers['If-None-Match'], _etag);
      return response.future;
    });
    expect(requests, 0);
    expect(repository.hasSnapshot, isTrue);
    final observer = sqlite3.open(path);
    addTearDown(observer.close);
    final before = observer.select('PRAGMA data_version').single.values.single;
    final pending = repository.refresh();
    expect(identical(pending, repository.refresh()), isTrue);
    expect(repository.query().length, 2);
    response.complete(http.Response('', 304, headers: {'etag': '"ignored"'}));
    expect((await pending).status, CatalogRefreshStatus.notModified);
    expect(requests, 1);
    expect(observer.select('PRAGMA data_version').single.values.single, before);
    expect(observer.select('SELECT etag FROM catalog_meta').single['etag'], _etag);
  });

  test('dashboard v3 cache refreshes without losing favorites or downgrading', () async {
    const checked = 1730000000000;
    const updatedEtag = '"updated"';
    final favorites = CatalogFilter(favoritesOnly: true);
    await open((_) async => _snapshot());
    await expectUpdated();
    await repository.setFavorite('song-a', true);
    await repository.setFavorite('missing-song', true);
    await repository.close();
    client.close();

    final db = sqlite3.open(path);
    addTearDown(db.close);
    // Reproduce the dashboard's v2-to-v3 migration and cached freshness state.
    db.execute('''
      ALTER TABLE catalog_meta ADD COLUMN last_checked INTEGER;
      UPDATE catalog_meta SET last_checked = $checked WHERE id = 1;
      PRAGMA user_version = 3;
    ''');
    void expectMetadata(String etag, int? lastChecked) {
      expect(db.select('PRAGMA user_version').single.values.single, 3);
      expect(db.select('SELECT * FROM catalog_meta').single, {
        'id': 1, 'etag': etag, 'last_checked': lastChecked,
      });
    }

    final validators = <String?>[];
    await open((request) async {
      validators.add(request.headers['If-None-Match']);
      return switch (validators.length) {
        1 => _snapshot(),
        2 => _snapshot(invalidAlias: true, etag: updatedEtag),
        3 => _snapshot(includeFavoriteSong: false, etag: updatedEtag),
        _ => http.Response('', 304, headers: {'etag': '"ignored"'}),
      };
    });
    expect(validators, isEmpty);
    expect(repository.hasSnapshot, isTrue);
    expect(_ids(repository.query(filter: favorites)), ['dx-master', 'dx-remaster']);
    expectMetadata(_etag, checked);
    await expectUpdated();
    expectMetadata(_etag, checked);
    expect((await repository.refresh()).status, CatalogRefreshStatus.failed);
    expectMetadata(_etag, checked);
    expect(_ids(repository.query(filter: favorites)), ['dx-master', 'dx-remaster']);
    await expectUpdated();
    expectMetadata(updatedEtag, null);
    expect(repository.query(filter: favorites), isEmpty);
    final before304 = db.select('PRAGMA data_version').single.values.single;
    expect((await repository.refresh()).status, CatalogRefreshStatus.notModified);
    expect(db.select('PRAGMA data_version').single.values.single, before304);
    expectMetadata(updatedEtag, null);
    expect(validators, [_etag, _etag, _etag, updatedEtag]);

    await repository.close();
    client.close();
    await open((request) async {
      expect(request.headers['If-None-Match'], updatedEtag);
      return _snapshot();
    });
    expect(repository.hasSnapshot, isTrue);
    expectMetadata(updatedEtag, null);
    expect(db.select('SELECT song_id FROM favorites ORDER BY song_id').map(
      (row) => row['song_id'],
    ), ['missing-song', 'song-a']);
    await expectUpdated();
    expectMetadata(_etag, null);
    expect(_ids(repository.query(filter: favorites)), ['dx-master', 'dx-remaster']);
  });

  test('future schema versions are rejected without modifying the cache', () async {
    await open((_) async => _snapshot());
    await expectUpdated();
    await repository.close();
    final db = sqlite3.open(path);
    addTearDown(db.close);
    db.execute('PRAGMA user_version = 4');
    final before = db.select('PRAGMA data_version').single.values.single;

    await expectLater(
      CatalogRepository.open(databasePath: path),
      throwsA(isA<StateError>().having((e) => e.message, 'message', contains(': 4'))),
    );
    expect(db.select('PRAGMA user_version').single.values.single, 4);
    expect(db.select('PRAGMA data_version').single.values.single, before);
  });

  test('failed imports roll back; favorites survive missing songs and replacement', () async {
    var requestCount = 0;
    await open((request) async {
      requestCount++;
      if (requestCount > 1 && requestCount < 6) {
        expect(request.headers['If-None-Match'], _etag);
      }
      return switch (requestCount) {
        1 => _snapshot(),
        2 => http.Response('down', 503),
        3 => http.Response('{', 200),
        4 => _snapshot(invalidAlias: true, etag: '"bad"'),
        5 => _snapshot(includeFavoriteSong: false, etag: null),
        _ => _snapshot(),
      };
    });
    await expectUpdated();
    final favoriteFilter = CatalogFilter(favoritesOnly: true);
    await repository.setFavorite('song-a', true);

    for (var i = 0; i < 3; i++) {
      final result = await repository.refresh();
      expect(result.status, CatalogRefreshStatus.failed);
      expect(result.error, isNotNull);
      expect(_ids(repository.query(filter: favoriteFilter)), ['dx-master', 'dx-remaster']);
    }
    await expectUpdated();
    expect(repository.query(filter: favoriteFilter), isEmpty);
    await repository.close();
    client.close();

    await open((request) async {
      expect(request.headers['If-None-Match'], isNull);
      return _snapshot();
    });
    expect(repository.hasSnapshot, isTrue);
    await expectUpdated();
    expect(repository.query(filter: favoriteFilter).every((chart) => chart.isFavorite), isTrue);
    expect(repository.query(filter: favoriteFilter).length, 2);
    await Future.wait([
      repository.setFavorite('song-a', true),
      repository.setFavorite('song-a', false),
    ]);
    expect(repository.query(filter: favoriteFilter), isEmpty);
  });

  test('legacy snapshot stays offline through failed backfills and reopen', () async {
    _createLegacySnapshot(path);
    final responses = [
      http.Response('', 304, headers: {'etag': '"unexpected"'}),
      http.Response('unavailable', 503),
      _snapshot(invalidAlias: true, etag: '"invalid"'),
      _snapshot(),
    ].iterator;
    var requests = 0;
    Future<http.Response> respond(http.Request request) async {
      expect(request.headers['If-None-Match'], isNull);
      requests++;
      expect(responses.moveNext(), isTrue);
      return responses.current;
    }

    final favorites = CatalogFilter(favoritesOnly: true, search: 'legacy alias');
    void expectLegacySnapshot() {
      expect(repository.hasSnapshot, isTrue);
      final chart = repository.query(filter: favorites).single;
      expect(chart.title, 'Legacy title');
      expect(chart.isFavorite, isTrue);
      expect(chart.internalLevel, 13.8);
      expect(chart.tags.single.name, 'Legacy tag');
      expect(chart.category, isNull);
      expect(chart.bpm, isNull);
      expect(chart.isLocked, isNull);
      expect(chart.serverIds, isNull);
      expect(repository.options().versions, ['Legacy release']);
    }

    await open(respond);
    expect(requests, 0);
    expectLegacySnapshot();
    final db = sqlite3.open(path);
    addTearDown(db.close);
    expect(db.select('PRAGMA user_version').single.values.single, 2);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    final migrated = db.select('PRAGMA data_version').single.values.single;
    for (var attempt = 0; attempt < 3; attempt++) {
      final result = await repository.refresh();
      expect(result.status, CatalogRefreshStatus.failed);
      if (attempt == 0) expect('${result.error}', contains('Unexpected 304'));
      expectLegacySnapshot();
      expect(db.select('SELECT etag FROM catalog_meta').single['etag'], isNull);
      expect(db.select('PRAGMA data_version').single.values.single, migrated);
    }

    await repository.close();
    client.close();
    await open(respond);
    expectLegacySnapshot();
    await expectUpdated();
    expect(requests, 4);
    final backfilled = repository.query(filter: CatalogFilter(favoritesOnly: true));
    expect(backfilled, hasLength(2));
    expect(backfilled.first.category, 'POPS & ANIME');
    expect(backfilled.last.serverIds, contains('usa'));
    expect(db.select('SELECT etag FROM catalog_meta').single['etag'], _etag);
    expect(db.select('SELECT song_id FROM favorites ORDER BY song_id').map(
      (row) => row['song_id'],
    ), ['missing-song', 'song-a']);

    await repository.close();
    client.close();
    await open((request) async {
      expect(request.headers['If-None-Match'], _etag);
      return http.Response('', 304);
    });
    expect((await repository.refresh()).status, CatalogRefreshStatus.notModified);
  });

  test('a migration failure rolls back schema changes and ETag invalidation', () async {
    _createLegacySnapshot(path);
    final db = sqlite3.open(path);
    addTearDown(db.close);
    db.execute('DROP INDEX variants_type; CREATE INDEX variants_type ON songs(title)');

    await expectLater(CatalogRepository.open(databasePath: path), throwsA(isA<SqliteException>()));
    expect(db.select('PRAGMA user_version').single.values.single, 1);
    expect(db.select('SELECT etag FROM catalog_meta').single['etag'], '"legacy"');
    expect(db.select('PRAGMA table_info(songs)').map((row) => row['name']), isNot(contains('category')));
    expect(db.select('SELECT count(*) AS count FROM chart_variants').single['count'], 2);
    expect(db.select('SELECT count(*) AS count FROM favorites').single['count'], 2);

    db.execute('DROP INDEX variants_type');
    await open((_) async => _snapshot());
    expect(repository.query().single.title, 'Legacy title');
  });

  test('ratings follow effective regional internal levels', () async {
    await open((_) async => _snapshot());
    await expectUpdated();

    CatalogChart remaster(CatalogServer server) => repository.query(
      filter: CatalogFilter(server: server, difficulties: const {ChartDifficulty.remaster}),
    ).single;
    expect(remaster(CatalogServer.all).ratingMilestones!.first.rating, 315);
    expect(remaster(CatalogServer.intl).ratingMilestones!.first.rating, 310);
    expect(remaster(CatalogServer.jp).ratingMilestones!.first.rating, 315);
    expect(remaster(CatalogServer.cn).ratingMilestones!.first.rating, 319);
  });

  test('missing input stays unknown and a regional level can fill its own variant', () async {
    final payload = jsonDecode(_snapshot().body) as Map<String, dynamic>;
    final song = (payload['songs'] as List).first as Map<String, dynamic>;
    final sheets = song['sheets'] as List;
    (sheets[0] as Map<String, dynamic>).remove('serverIds');
    (sheets[1] as Map<String, dynamic>).remove('internalLevelValue');
    song.remove('isLocked');
    await open((_) async => http.Response.bytes(utf8.encode(jsonEncode(payload)), 200));
    await expectUpdated();

    final all = repository.query(filter: CatalogFilter(server: CatalogServer.all));
    expect(all.first.serverIds, isNull);
    expect(all.first.isLocked, isNull);
    expect(all[1].ratingMilestones, isNull);
    final intl = repository.query().single;
    expect(intl.chartId, 'dx-remaster');
    expect(intl.ratingMilestones!.first.rating, 310);
  });

  test('live catalog imports and serves chart pages', () async {
    final upstream = http.Client();
    addTearDown(upstream.close);
    final validators = <String?>[];
    final responses = <http.Response>[];
    await open((request) async {
      validators.add(request.headers['If-None-Match']);
      final response = await upstream.get(request.url, headers: request.headers);
      responses.add(response);
      return response;
    });
    await expectUpdated();
    expect(repository.query().length, 50);
    expect(repository.options().tags, isNotEmpty);
    expect(repository.options(server: CatalogServer.cn).levels, isNotEmpty);
    final db = sqlite3.open(path);
    try {
      expect(db.select('SELECT 1 FROM songs WHERE category IS NOT NULL AND bpm IS NOT NULL LIMIT 1'), isNotEmpty);
      expect(db.select('SELECT 1 FROM songs WHERE is_locked = 1 LIMIT 1'), isNotEmpty);
      expect(db.select('SELECT 1 FROM songs WHERE bpm IS NULL LIMIT 1'), isNotEmpty);
      expect(db.select('SELECT 1 FROM charts WHERE server_ids = ? LIMIT 1', ['[]']), isNotEmpty);
      final usa = db.select('''
        SELECT songs.title, charts.id FROM charts JOIN songs ON songs.id = charts.song_id
        WHERE instr(server_ids, '"usa"') > 0 LIMIT 1
      ''').single;
      final matches = repository.query(filter: CatalogFilter(
        server: CatalogServer.all, search: usa['title'] as String, difficulties: const {},
      ), limit: 200);
      expect(matches.singleWhere((chart) => chart.chartId == usa['id']).serverIds, contains('usa'));
    } finally {
      db.close();
    }
    final repeat = await repository.refresh();
    final etag = responses.first.headers['etag'];
    expect(etag, isNotNull);
    expect(validators, [null, etag]);
    // The CDN can return a full snapshot even for a conditional request.
    expect(responses.last.statusCode, anyOf(200, 304));
    expect(repeat.status, responses.last.statusCode == 304
      ? CatalogRefreshStatus.notModified
      : CatalogRefreshStatus.updated, reason: '${repeat.error}');
    expect(repository.query().length, 50);
  }, skip: !const bool.fromEnvironment('LIVE_CATALOG'));
}

Iterable<String> _ids(List<CatalogChart> charts) => charts.map((chart) => chart.chartId);

Map<String, Object?> _chart(String id, {
  String type = 'dx',
  String difficulty = 'remaster',
  String level = '14',
  double? internalLevel = 14.0,
  List<String>? servers = const ['intl', 'jp', 'cn', 'usa'],
  Map<String, Object> overrides = const {},
}) => {
  'id': id, 'type': type, 'difficulty': difficulty, 'level': level,
  'internalLevelValue': internalLevel, 'serverIds': ?servers,
  'serverOverrides': overrides, 'version': 'Canonical',
  'noteCounts': {'tap': 30, 'hold': 5, 'slide': 10, 'break': 2, 'total': 47},
};

http.Response _snapshot({
  bool invalidAlias = false,
  bool includeFavoriteSong = true,
  String? etag = _etag,
}) => http.Response(jsonEncode({
  'schemaVersion': 1,
  'versions': [
    {'version': 'Canonical', 'releaseDate': '2024-01-01'},
    {'version': 'Intl release', 'releaseDate': '2024-10-01'},
  ],
  'songs': [
    if (includeFavoriteSong) {
      'id': 'song-a', 'title': '\u00c9clair', 'artist': 'An Artist',
      'imageName': 'cover-a',
      'category': 'POPS & ANIME', 'bpm': 181.5, 'isLocked': true,
      'sheets': [
        _chart('dx-master', difficulty: 'master', level: '13', internalLevel: 13.2, servers: ['intl']),
        _chart('dx-remaster', overrides: {
          'intl': {'level': '13+', 'levelValue': 13.8, 'version': 'Intl release'},
          'cn': {'levelValue': 14.2},
        }),
        _chart('std-expert', type: 'std', difficulty: 'expert', level: '12', internalLevel: 12.0, servers: ['jp']),
      ],
    },
    {
      'id': 'song-b', 'title': '\u96ea', 'artist': 'Other',
      'isLocked': false,
      'sheets': [
        _chart('std-basic-unlisted', type: 'std', difficulty: 'basic', level: '5', internalLevel: null, servers: []),
        _chart('utage-only', type: 'utage', difficulty: 'special'),
      ],
    },
  ],
  'aliases': [
    if (includeFavoriteSong) {'song_id': 'song-a', 'name': 'Alternate name'},
    if (invalidAlias) {'song_id': 'unknown', 'name': 'Invalid'},
  ],
  'tagGroups': [{'id': 1, 'localized_name': {'en': 'Patterns'}}],
  'tags': [
    {'id': 1, 'group_id': 1, 'localized_name': {'en': 'Burst'}, 'localized_description': {'en': 'English description'}},
    {'id': 2, 'group_id': 1, 'localized_name': {'en': 'Stamina'}},
  ],
  'tagSongs': [
    if (includeFavoriteSong)
      for (final (chart, difficulty, tagId) in [
        ('dx-master', 'master', 1), ('dx-remaster', 'remaster', 1),
        ('dx-remaster', 'remaster', 2), ('dx-remaster', 'remaster', 2),
      ]) {'sheet_id': chart, 'song_id': 'song-a', 'sheet_type': 'dx', 'sheet_difficulty': difficulty, 'tag_id': tagId},
  ],
}), 200, headers: {
  'content-type': 'application/json; charset=utf-8',
  'etag': ?etag,
});

void _createLegacySnapshot(String path) {
  final db = sqlite3.open(path);
  try {
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('''
      PRAGMA foreign_keys = ON;
      CREATE TABLE catalog_meta (id INTEGER PRIMARY KEY CHECK (id = 1), etag TEXT);
      CREATE TABLE favorites (song_id TEXT PRIMARY KEY) WITHOUT ROWID;
      CREATE TABLE songs (
        id TEXT PRIMARY KEY, title TEXT NOT NULL, artist TEXT NOT NULL,
        image_name TEXT, title_search TEXT NOT NULL, artist_search TEXT NOT NULL
      );
      CREATE TABLE aliases (
        song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
        name TEXT NOT NULL, PRIMARY KEY (song_id, name)
      ) WITHOUT ROWID;
      CREATE TABLE charts (
        id TEXT PRIMARY KEY, song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
        type TEXT NOT NULL, difficulty TEXT NOT NULL, note_designer TEXT, comment TEXT,
        tap INTEGER, hold INTEGER, slide INTEGER, touch INTEGER, break_notes INTEGER,
        total INTEGER
      );
      CREATE INDEX charts_song ON charts(song_id);
      CREATE TABLE chart_variants (
        server TEXT NOT NULL, chart_id TEXT NOT NULL REFERENCES charts(id) ON DELETE CASCADE,
        type TEXT NOT NULL, difficulty TEXT NOT NULL, level TEXT NOT NULL,
        internal_level REAL NOT NULL, version TEXT NOT NULL,
        PRIMARY KEY (server, chart_id)
      ) WITHOUT ROWID;
      CREATE INDEX variants_chart ON chart_variants(chart_id);
      CREATE INDEX variants_internal ON chart_variants(server, internal_level);
      CREATE INDEX variants_level ON chart_variants(server, level);
      CREATE INDEX variants_version ON chart_variants(server, version);
      CREATE INDEX variants_difficulty ON chart_variants(server, difficulty, type, internal_level);
      CREATE INDEX variants_type ON chart_variants(server, type, internal_level);
      CREATE TABLE versions (name TEXT PRIMARY KEY, release_date TEXT NOT NULL) WITHOUT ROWID;
      CREATE TABLE tags (
        id INTEGER PRIMARY KEY, name TEXT NOT NULL, description TEXT, group_name TEXT NOT NULL
      );
      CREATE TABLE chart_tags (
        chart_id TEXT NOT NULL REFERENCES charts(id) ON DELETE CASCADE,
        tag_id INTEGER NOT NULL REFERENCES tags(id), PRIMARY KEY (chart_id, tag_id)
      ) WITHOUT ROWID;
      CREATE INDEX chart_tags_tag ON chart_tags(tag_id, chart_id);

      INSERT INTO catalog_meta VALUES (1, '"legacy"');
      INSERT INTO favorites VALUES ('song-a'), ('missing-song');
      INSERT INTO songs VALUES ('song-a', 'Legacy title', 'Artist', NULL, 'legacy title', 'artist');
      INSERT INTO aliases VALUES ('song-a', 'legacy alias');
      INSERT INTO charts (id, song_id, type, difficulty) VALUES ('dx-remaster', 'song-a', 'dx', 'remaster');
      INSERT INTO chart_variants VALUES
        ('intl', 'dx-remaster', 'dx', 'remaster', '13+', 13.8, 'Legacy release'),
        ('all', 'dx-remaster', 'dx', 'remaster', '14', 14.0, 'Canonical');
      INSERT INTO versions VALUES ('Legacy release', '2024-01-01');
      INSERT INTO tags VALUES (1, 'Legacy tag', NULL, 'Patterns');
      INSERT INTO chart_tags VALUES ('dx-remaster', 1);
      PRAGMA user_version = 1;
    ''');
  } finally {
    db.close();
  }
}