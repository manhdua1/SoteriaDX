import 'package:soteria_dx/data/repositories/arcade_repository.dart';
import 'package:soteria_dx/data/services/arcade_api.dart';
import 'package:soteria_dx/data/services/arcade_favorites_store.dart';
import 'package:soteria_dx/data/services/arcade_json.dart';
import 'package:soteria_dx/data/services/arcade_location.dart';
import 'package:soteria_dx/domain/models/arcade.dart';

class ArcadeFixture implements ArcadeApi, ArcadeFavoritesStore, ArcadeLocation {
  final viewportCalls = <({ArcadeBounds bounds, String gameId})>[];
  final saved = <String, ArcadeVenue>{};
  int gamesCalls = 0;
  int savedReads = 0;
  int locationCalls = 0;
  bool offline = false;
  Future<ArcadeJson> Function(ArcadeBounds, String)? venues;
  Future<ArcadePoint> Function()? location;

  ArcadeRepository repository() => ArcadeRepository(api: this, favorites: this);

  @override
  Future<ArcadeJson> fetchGames() async {
    gamesCalls++;
    if (offline) throw StateError('offline');
    return {
      'items': [
        {'id': 'maimai', 'name': 'maimai DX'},
        {'id': 'chunithm', 'name': 'CHUNITHM'},
      ],
    };
  }

  @override
  Future<ArcadeJson> fetchVenues(ArcadeBounds box, {required String gameId}) async {
    viewportCalls.add((bounds: box, gameId: gameId));
    if (offline) throw StateError('offline');
    return venues == null ? arcadeItems() : await venues!(box, gameId);
  }

  @override
  Future<ArcadePoint> locate() async {
    locationCalls++;
    if (location != null) return location!();
    throw const ArcadeLocationException(ArcadeLocationFailure.denied);
  }

  @override
  Future<List<ArcadeVenue>> list() async {
    savedReads++;
    return saved.values.toList();
  }

  @override
  Future<ArcadeVenue?> find(String id) async => saved[id];

  @override
  Future<void> save(ArcadeVenue venue) async => saved[venue.id] = venue;

  @override
  Future<void> remove(String id) async => saved.remove(id);
}

ArcadeJson arcadeItems({String name = 'Saigon Arcade', double lat = 10.7769,
    double lon = 106.7009}) => {
  'items': [
    {
      'id': name,
      'name': name,
      'latitude': lat,
      'longitude': lon,
      'address': '12 Example Street',
      'city': 'Ho Chi Minh City',
      'installations': [
        {
          'gameId': 'maimai',
          'status': 'online',
          'network': 'ALL.Net',
          'region': 'INTL',
          'machineCount': 2,
          'observedAt': '2026-01-31T12:58:26Z',
        },
        {'gameId': 'chunithm', 'gameName': 'CHUNITHM'},
      ],
    },
  ],
};