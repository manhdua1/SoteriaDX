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

  test('live catalog imports and serves chart pages', () async {
    client = http.Client();
    repository = await CatalogRepository.open(databasePath: path, client: client);
    await expectUpdated();
    expect(repository.query().length, 50);
    expect(repository.options().tags, isNotEmpty);
    expect(repository.options(server: CatalogServer.cn).levels, isNotEmpty);
    final repeat = await repository.refresh();
    expect(repeat.status, CatalogRefreshStatus.notModified, reason: '${repeat.error}');
  }, skip: !const bool.fromEnvironment('LIVE_CATALOG'));
}

Iterable<String> _ids(List<CatalogChart> charts) => charts.map((chart) => chart.chartId);

Map<String, Object> _chart(String id, {
  String type = 'dx',
  String difficulty = 'remaster',
  String level = '14',
  double internalLevel = 14.0,
  List<String> servers = const ['intl', 'jp', 'cn'],
  Map<String, Object> overrides = const {},
}) => {
  'id': id, 'type': type, 'difficulty': difficulty, 'level': level,
  'internalLevelValue': internalLevel, 'serverIds': servers,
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
      'sheets': [
        _chart('std-basic-unlisted', type: 'std', difficulty: 'basic', level: '5', internalLevel: 5.0, servers: []),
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