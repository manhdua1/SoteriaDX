import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soteria_dx/data/repositories/preview_repository.dart';
import 'package:sqlite3/sqlite3.dart';

const _id = 'dsht_2222222222';
const _otherId = 'dsht_3333333333';
const _tag = 'W/"preview,1"';
final _origin = Uri.parse('https://preview.example');

http.Response _payload({
  Map<String, Object?> overrides = const {},
  String? etag = _tag,
}) => http.Response(
  jsonEncode({
    'sheetId': _id,
    'simai': '(120){4}1,E',
    'initialBpm': 120,
    'offsetMs': -200,
    'version': 1,
    'checksum': 'a' * 64,
    'updatedAt': '2026-12-01T00:00:00.000Z',
    ...overrides,
  }),
  200,
  headers: {'content-type': 'application/json; charset=UTF-8', 'etag': ?etag},
);

Matcher _failure(PreviewFailureKind kind) =>
    isA<PreviewFailure>().having((r) => r.kind, 'kind', kind);

Matcher _ready(PreviewFailureKind? stale, {int position = 1}) =>
    isA<PreviewReady>()
        .having((r) => r.staleBecause, 'staleBecause', stale)
        .having(
          (r) => r.timeline.notes.single.position.index,
          'position',
          position,
        );

void main() {
  late Directory temp;
  String databasePath() =>
      '${temp.path}${Platform.pathSeparator}previews.sqlite';

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('preview-cache-');
    addTearDown(() async {
      await temp.delete(recursive: true);
    });
  });

  Future<PreviewRepository> open(
    http.Client client, {
    Uri? endpoint,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final repo = await PreviewRepository.open(
      databasePath: databasePath(),
      endpoint: endpoint ?? _origin,
      requestTimeout: timeout,
      client: client,
    );
    addTearDown(() async {
      await repo.close();
      client.close();
    });
    return repo;
  }

  test('does not revalidate a persisted body that fails to compile', () async {
    final repo = await open(MockClient((_) async => _payload()));
    expect(await repo.load(_id), _ready(null));
    await repo.close();

    final db = sqlite3.open(databasePath());
    try {
      final invalid = _payload(overrides: {'simai': '(120){4}1,'});
      db.execute('UPDATE previews SET payload = ?', [invalid.bodyBytes]);
    } finally {
      db.close();
    }

    final restarted = await open(
      MockClient((request) async {
        expect(request.headers['if-none-match'], isNull);
        return _payload();
      }),
    );
    expect(await restarted.load(_id), _ready(null));
  });

  test('does not request at open; validates the ID and preserves the exact ETag on restart', () async {
    var requests = 0;
    final repo = await open(
      MockClient((request) async {
        requests++;
        expect(request.url, _origin.resolve('/api/v1/previews/$_id'));
        expect(request.method, 'GET');
        expect(request.followRedirects, isFalse);
        expect(request.headers['if-none-match'], isNull);
        return _payload();
      }),
    );
    expect(
      await repo.load('manifest'),
      _failure(PreviewFailureKind.invalidChart),
    );
    expect(requests, 0);
    final result = await repo.load(_id);
    expect(result, _ready(null));
    expect((result as PreviewReady).timeline.notes.single.hitUs, -200000);
    await repo.close();
    expect(requests, 1);

    final restarted = await open(
      MockClient((request) async {
        expect(request.headers['if-none-match'], _tag);
        return http.Response('', 304, headers: {'etag': _tag});
      }),
    );
    expect(await restarted.load(_id), _ready(null));
    await restarted.close();

    final offline = await open(
      MockClient((_) async => throw const SocketException('offline')),
    );
    expect(await offline.load(_id), _ready(PreviewFailureKind.unavailable));
    expect(
      await offline.load(_otherId),
      _failure(PreviewFailureKind.unavailable),
    );
  });

  test(
    'bad replacements never overwrite a valid row; a valid change does',
    () async {
      var response = _payload();
      final repo = await open(MockClient((_) async => response));
      expect(await repo.load(_id), _ready(null));
      for (final invalid in [
        _payload(overrides: {'sheetId': _otherId}),
        _payload(overrides: {'simai': '(120){4}1,'}),
        _payload(overrides: {'initialBpm': 0}),
        _payload(overrides: {'offsetMs': 1.5}),
        _payload(overrides: {'version': 9007199254740992}),
        _payload(overrides: {'checksum': 'invalid'}),
        _payload(overrides: {'updatedAt': '2026-02-30T00:00:00.000Z'}),
        _payload(etag: '*'),
        _payload(etag: null),
        http.Response(
          '{',
          200,
          headers: {'content-type': 'application/json', 'etag': _tag},
        ),
        http.Response(
          'x' * (1024 * 1024 + 1),
          200,
          headers: {'content-type': 'application/json', 'etag': _tag},
        ),
      ]) {
        response = invalid;
        expect(await repo.load(_id), _ready(PreviewFailureKind.invalidChart));
      }
      response = http.Response('', 304, headers: {'etag': '"unexpected"'});
      expect(await repo.load(_id), _ready(PreviewFailureKind.unavailable));
      response = _payload(
        overrides: {'simai': '(120){4}3,E', 'version': 2},
        etag: '"changed"',
      );
      expect(await repo.load(_id), _ready(null, position: 3));
      await repo.close();

      final restarted = await open(
        MockClient((request) async {
          expect(request.headers['if-none-match'], '"changed"');
          return http.Response('', 304, headers: {'etag': '"changed"'});
        }),
      );
      expect(await restarted.load(_id), _ready(null, position: 3));
    },
  );

  test(
    '404 evicts persistently, unlike other failures; endpoints are isolated',
    () async {
      final original = await open(MockClient((_) async => _payload()));
      expect(await original.load(_id), _ready(null));
      await original.close();

      final other = await open(
        MockClient((request) async {
          expect(request.headers['if-none-match'], isNull);
          return http.Response('', 404);
        }),
        endpoint: Uri.parse('https://other.example:8443'),
      );
      expect(await other.load(_id), _failure(PreviewFailureKind.absent));

      final removing = await open(
        MockClient((request) async {
          expect(request.headers['if-none-match'], _tag);
          return http.Response('', 404);
        }),
        endpoint: _origin.replace(path: '/'),
      );
      expect(await removing.load(_id), _failure(PreviewFailureKind.absent));
      await removing.close();

      final offline = await open(
        MockClient((request) async {
          expect(request.headers['if-none-match'], isNull);
          return http.Response('', 503);
        }),
      );
      expect(await offline.load(_id), _failure(PreviewFailureKind.unavailable));
    },
  );

  test(
    'bounds an unfinished HTTP body, aborts it, and shares concurrent loads',
    () async {
      var requests = 0;
      final aborted = <Future<void>>[];
      final client = MockClient.streaming((request, _) async {
        requests++;
        if (requests == 1) {
          final payload = _payload();
          return http.StreamedResponse(
            Stream.value(payload.bodyBytes),
            200,
            headers: payload.headers,
          );
        }
        aborted.add((request as http.AbortableRequest).abortTrigger!);
        final body = StreamController<List<int>>();
        unawaited(aborted.last.then((_) => body.close()));
        return http.StreamedResponse(
          body.stream,
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final repo = await open(
        client,
        timeout: const Duration(milliseconds: 100),
      );
      expect(await repo.load(_id), _ready(null));
      final cached = repo.load(_id);
      expect(repo.load(_id), same(cached));
      expect(await cached, _ready(PreviewFailureKind.timeout));
      expect(requests, 2);
      expect(await repo.load(_otherId), _failure(PreviewFailureKind.timeout));
      await Future.wait(aborted).timeout(const Duration(seconds: 1));
    },
  );

  test('cold invalid and protocol responses are typed; nonloopback HTTP is rejected', () async {
    var response = _payload(overrides: {'sheetId': _otherId});
    final repo = await open(MockClient((_) async => response));
    expect(await repo.load(_id), _failure(PreviewFailureKind.invalidChart));
    response = http.Response('', 304, headers: {'etag': _tag});
    expect(await repo.load(_id), _failure(PreviewFailureKind.unavailable));
    response = http.Response(
      '',
      302,
      headers: {'location': 'https://elsewhere.example'},
    );
    expect(await repo.load(_id), _failure(PreviewFailureKind.unavailable));
    final client = MockClient((_) async => _payload());
    addTearDown(client.close);
    await expectLater(
      open(client, endpoint: Uri.parse('http://preview.example')),
      throwsArgumentError,
    );
  });
}
