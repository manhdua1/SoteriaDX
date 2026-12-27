import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soteria_dx/data/repositories/arcade_repository.dart';
import 'package:soteria_dx/data/services/arcade_api.dart';
import 'package:soteria_dx/data/services/arcade_favorites_store.dart';
import 'package:soteria_dx/domain/models/arcade.dart';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
);

Map<String, Object?> _venue(String id, num? lat, num? lon, [
  List<Object?> installations = const [{'gameId': 'maimai'}],
]) => {
  'id': id,
  'name': 'Arcade $id',
  'latitude': lat,
  'longitude': lon,
  'installations': installations,
};

ArcadeRepository _repository(MockClient client) => ArcadeRepository(
  api: DxRatingArcadeApi(client: client, baseUri: Uri.parse('https://example.test/custom/')),
  favorites: SqliteArcadeFavoritesStore(),
);

void main() {
  test('live DXRating smoke test', () async {
    final client = http.Client();
    addTearDown(client.close);
    final repository = ArcadeRepository(
      api: DxRatingArcadeApi(client: client),
      favorites: SqliteArcadeFavoritesStore(),
    );
    expect((await repository.listGames()).map((game) => game.id), contains('maimai'));
    final matches = await repository.searchViewport(
      ArcadeBounds(south: 10.5, north: 11, west: 106.4, east: 106.95),
    );
    expect(matches, isNotEmpty);
    expect(matches.expand((match) => match.installations).map((item) => item.gameId),
        everyElement('maimai'));

    // Use the supplied unfiltered URL, then exercise the same repository decoder.
    final original = Uri.parse('https://miruku.dxrating.net/api/v1/arcades/venues?'
        'minLatitude=10.5&maxLatitude=11&minLongitude=106.4&maxLongitude=106.95');
    final exactQuery = _repository(MockClient((request) {
      expect(request.url.path, '/custom/arcades/venues');
      expect(request.url.queryParameters['games'], 'maimai');
      return client.get(original, headers: request.headers);
    }));
    final originalMatches = await exactQuery.searchViewport(
      ArcadeBounds(south: 10.5, north: 11, west: 106.4, east: 106.95),
    );
    expect(originalMatches, isNotEmpty);
  }, skip: Platform.environment['SOTERIADX_LIVE_ARCADES'] != '1');

  test('loads games from the configured API, preserving UTF-8', () async {
    final repository = _repository(MockClient((request) async {
      expect(request.url.path, '/custom/arcades/games');
      expect(request.url.query, isEmpty);
      return _json({'items': [
        {'id': 'museca', 'name': 'M\u00daSECA', 'manufacturer': 'KONAMI'},
        {'id': 'museca'},
        {'name': 'Invalid'},
        null,
      ]});
    }));
    final game = (await repository.listGames()).single;
    expect(game.name, 'M\u00daSECA');
    expect(game.manufacturer, 'KONAMI');
  });

  test('splits wrapped bounds, deduplicates, and filters nested games', () async {
    final requests = <Map<String, String>>[];
    const install = {
      'id': 'install-1', 'gameId': 'chunithm', 'status': 'online',
      'network': 'ALL.Net', 'region': 'INTL', 'machineCount': 3,
      'confidence': 0.8, 'observedAt': '2026-01-31T12:58:26.000Z',
    };
    final repository = _repository(MockClient((request) async {
      expect(request.url.path, '/custom/arcades/venues');
      requests.add(request.url.queryParameters);
      final western = request.url.queryParameters['minLongitude'] == '-180.0';
      return _json({
        'chains': [{'id': 'chain', 'name': 'Game Center'}],
        'items': [
          {..._venue('edge', 0, western ? -180 : 180, [
            install, {'gameId': 'maimai'}, 42,
          ]), 'chainId': 'chain'},
          if (western) _venue('west', 0, -179, [
            {'gameId': 'chunithm', 'observedAt': 'bad', 'machineCount': -1, 'status': 42},
          ]),
          _venue('other-game', 0, 180),
          _venue('outside', 0, 0, [install]),
          _venue('no-coordinate', null, 180, [install]),
          _venue('invalid-coordinate', 0, 181, [install]),
        ],
      });
    }));
    final matches = await repository.searchViewport(
      ArcadeBounds.fromCenter(
        south: -5, north: 5, longitudeCenter: 179, longitudeWidth: 18,
      ),
      gameId: 'chunithm',
    );
    expect(requests, [
      {'minLatitude': '-5.0', 'maxLatitude': '5.0', 'minLongitude': '170.0', 'maxLongitude': '180.0', 'games': 'chunithm'},
      {'minLatitude': '-5.0', 'maxLatitude': '5.0', 'minLongitude': '-180.0', 'maxLongitude': '-172.0', 'games': 'chunithm'},
    ]);
    expect(matches.map((match) => match.venue.id), ['edge', 'west']);
    final edge = matches.first;
    expect(edge.venue.chainName, 'Game Center');
    expect(edge.venue.installations, hasLength(2));
    expect(edge.distanceKm, isNull);
    final matching = edge.installations.single;
    expect(matching.status, 'online');
    expect(matching.network, 'ALL.Net');
    expect(matching.region, 'INTL');
    expect(matching.machineCount, 3);
    expect(matching.confidence, 0.8);
    expect(matching.observedAt, DateTime.utc(2026, 1, 31, 12, 58, 26));
    expect(matches.last.installations.single.observedAt, isNull);
    expect(matches.last.installations.single.machineCount, isNull);
    expect(matches.last.installations.single.status, isNull);
  });

  test('nearby skips box corners, expands, sorts and stops', () async {
    var count = 0;
    final repository = _repository(MockClient((request) async {
      count++;
      expect(request.url.queryParameters['games'], 'maimai');
      return _json({'items': count == 1 ? [
        _venue('corner', 0.08, 0.08),
      ] : [
        _venue('far', 0, 0.3),
        _venue('outside-circle', 0.4, 0.4),
        _venue('near', 0, 0.1),
      ]});
    }));
    final result = await repository.searchNearby(ArcadePoint(0, 0));
    expect(count, 2);
    expect(result.radiusKm, 50);
    expect(result.matches.map((match) => match.venue.id), ['near', 'far']);
    expect(result.matches.first.distanceKm, closeTo(11.12, 0.02));
  });

  test('nearby crosses the antimeridian and stops at 10 km', () async {
    var count = 0;
    final repository = _repository(MockClient((request) async {
      count++;
      return _json({'items': [
        if (request.url.queryParameters['minLongitude'] == '-180.0')
          _venue('across', 0, -179.98),
      ]});
    }));
    final result = await repository.searchNearby(ArcadePoint(0, 179.98));
    expect(count, 2);
    expect(result.radiusKm, 10);
    expect(result.matches.single.distanceKm, closeTo(4.45, 0.02));
  });

  test('empty nearby reports 100 km; polar and worldwide bounds are valid', () async {
    final requests = <Map<String, String>>[];
    final repository = _repository(MockClient((request) async {
      requests.add(request.url.queryParameters);
      return _json({'items': []});
    }));
    final result = await repository.searchNearby(ArcadePoint(90, 0));
    expect(result.radiusKm, 100);
    expect(result.matches, isEmpty);
    expect(requests, hasLength(3));
    expect(requests.every((query) => query['minLongitude'] == '-180.0' &&
        query['maxLongitude'] == '180.0'), isTrue);
    final world = ArcadeBounds(south: -90, north: 90, west: 10, east: 370);
    expect(world.queryBoxes.single.contains(ArcadePoint(-50, -80)), isTrue);
  });

  test('HTTP errors and invalid JSON envelopes are not empty results', () async {
    final unavailable = _repository(MockClient((_) async => http.Response('', 503)));
    await expectLater(unavailable.listGames(), throwsA(isA<ArcadeApiException>()
        .having((error) => error.statusCode, 'status code', 503)));
    final malformed = _repository(MockClient((_) async => _json({'items': {}})));
    await expectLater(malformed.listGames(), throwsFormatException);
  });

  test('reopens, updates and removes full saved venue snapshots offline', () async {
    final directory = await Directory.systemTemp.createTemp('arcade_favorites_');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/favorites.sqlite3';
    ArcadeRepository offlineRepository() => ArcadeRepository(
      api: DxRatingArcadeApi(client: MockClient((_) async => throw StateError('offline'))),
      favorites: SqliteArcadeFavoritesStore(databasePath: () async => path),
    );
    final venue = ArcadeVenue(
      id: 'saved', name: 'Saved venue', point: ArcadePoint(10, 106),
      address: 'Some address', countryCode: 'VN', chainId: 'chain', chainName: 'Chain',
      installations: [
        ArcadeInstallation(id: 'a', gameId: 'maimai', observedAt: DateTime.utc(2026), machineCount: 2),
        const ArcadeInstallation(id: 'b', gameId: 'chunithm', network: 'ALL.Net'),
      ],
    );
    await offlineRepository().saveFavorite(venue);
    final reopened = offlineRepository();
    final saved = (await reopened.listFavorites()).single;
    expect(saved.address, 'Some address');
    expect(saved.countryCode, 'VN');
    expect(saved.chainName, 'Chain');
    expect(saved.point?.longitude, 106);
    expect(saved.installations.map((item) => item.gameId), ['maimai', 'chunithm']);
    expect(saved.installations.first.observedAt, DateTime.utc(2026));
    expect(saved.installations.first.machineCount, 2);
    expect(saved.installations.last.network, 'ALL.Net');
    expect((await reopened.findFavorite('saved'))?.name, 'Saved venue');
    await reopened.saveFavorite(ArcadeVenue(id: 'saved', name: 'Updated', installations: []));
    expect((await reopened.listFavorites()).single.name, 'Updated');
    await reopened.removeFavorite('saved');
    expect(await offlineRepository().findFavorite('saved'), isNull);
  });
}