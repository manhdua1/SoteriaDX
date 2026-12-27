import '../../domain/models/arcade.dart';
import '../services/arcade_api.dart';
import '../services/arcade_favorites_store.dart';
import '../services/arcade_json.dart';

class ArcadeRepository {
  ArcadeRepository({required this._api, required this._favorites});

  final ArcadeApi _api;
  final ArcadeFavoritesStore _favorites;

  Future<List<ArcadeGame>> listGames() async {
    final json = await _api.fetchGames();
    final games = <String, ArcadeGame>{};
    final items = arcadeObjects(json['items']);
    for (final game in items.map(arcadeGameFromJson).nonNulls) {
      games.putIfAbsent(game.id, () => game);
    }
    return List.unmodifiable(games.values);
  }

  Future<List<ArcadeVenueMatch>> searchViewport(
    ArcadeBounds bounds, {
    String gameId = defaultArcadeGameId,
  }) async {
    if (gameId.trim().isEmpty) throw ArgumentError.value(gameId, 'gameId');
    final responses = await Future.wait([
      for (final box in bounds.queryBoxes)
        _api.fetchVenues(box, gameId: gameId),
    ]);
    final matches = <String, ArcadeVenueMatch>{};
    for (final response in responses) {
      final chains = <String, String>{};
      for (final chain in arcadeObjects(response['chains'])) {
        if (chain case {'id': final String id, 'name': final String name}) {
          chains[id] = name;
        }
      }
      for (final raw in arcadeObjects(response['items'])) {
        final venue = arcadeVenueFromJson(raw, chains: chains);
        final point = venue?.point;
        if (venue == null || point == null || !bounds.contains(point)) continue;
        final match = ArcadeVenueMatch(venue: venue, gameId: gameId);
        if (match.installations.isNotEmpty) {
          matches.putIfAbsent(venue.id, () => match);
        }
      }
    }
    return List.unmodifiable(matches.values);
  }

  Future<NearbyArcades> searchNearby(
    ArcadePoint center, {
    String gameId = defaultArcadeGameId,
  }) async {
    for (final radius in const [10.0, 50.0, 100.0]) {
      final candidates = await searchViewport(
        ArcadeBounds.around(center, radius),
        gameId: gameId,
      );
      final nearby = <ArcadeVenueMatch>[];
      for (final candidate in candidates) {
        final distance = center.distanceKmTo(candidate.venue.point!);
        if (distance <= radius) {
          nearby.add(
            ArcadeVenueMatch(
              venue: candidate.venue,
              gameId: gameId,
              distanceKm: distance,
            ),
          );
        }
      }
      if (nearby.isNotEmpty) {
        nearby.sort((a, b) {
          final order = a.distanceKm!.compareTo(b.distanceKm!);
          return order != 0 ? order : a.venue.id.compareTo(b.venue.id);
        });
        return NearbyArcades(radiusKm: radius, matches: nearby);
      }
    }
    return NearbyArcades(radiusKm: 100, matches: const []);
  }

  Future<List<ArcadeVenue>> listFavorites() => _favorites.list();
  Future<ArcadeVenue?> findFavorite(String venueId) => _favorites.find(venueId);
  Future<void> saveFavorite(ArcadeVenue venue) => _favorites.save(venue);
  Future<void> removeFavorite(String venueId) => _favorites.remove(venueId);
}