import 'package:flutter/foundation.dart';

import '../data/repositories/arcade_repository.dart';
import '../data/services/arcade_location.dart';
import '../domain/models/arcade.dart';

class ArcadeModel extends ChangeNotifier {
  ArcadeModel(this.repository, this.location);

  final ArcadeRepository repository;
  final ArcadeLocation location;
  static const defaultGame = ArcadeGame(id: defaultArcadeGameId, name: 'maimai DX');
  List<ArcadeGame> games = const [defaultGame];
  String game = defaultArcadeGameId;
  List<ArcadeVenueMatch> matches = const [];
  double? radius;
  bool loading = true;
  bool gamesFailed = false;
  String? message;
  VoidCallback? retry;
  Map<String, ArcadeVenue> saved = const {};
  bool reading = false;
  bool readFailed = false;
  bool writing = false;
  int _request = 0;
  bool _closed = false;

  Future<void> loadGames() async {
    gamesFailed = false;
    notifyListeners();
    try {
      final items = await repository.listGames();
      games = [defaultGame, ...items.where((g) => g.id != defaultGame.id)];
      gamesFailed = items.isEmpty;
    } catch (_) {
      gamesFailed = true;
    }
    if (!_closed) notifyListeners();
  }

  Future<void> search(ArcadeBounds bounds, {String? gameId}) async {
    final token = ++_request;
    if (gameId != null && gameId != game) {
      game = gameId;
      matches = const [];
      radius = null;
    }
    _start();
    try {
      final results = await repository.searchViewport(bounds, gameId: game);
      if (_request != token) return;
      matches = results;
      radius = null;
    } catch (_) {
      if (_request != token) return;
      _offline(() => search(bounds));
    }
    _finish();
  }

  Future<void> nearMe(ValueChanged<ArcadePoint> focus, {ArcadePoint? fix}) async {
    final token = ++_request;
    _start();
    final ArcadePoint point;
    try {
      point = fix ?? await location.locate();
    } catch (error) {
      if (_request != token) return;
      message = switch (error is ArcadeLocationException ? error.failure : null) {
        ArcadeLocationFailure.denied => 'Location denied. Browse the map instead.',
        ArcadeLocationFailure.deniedForever => 'Allow location in Settings or browse the map.',
        ArcadeLocationFailure.disabled => 'Location is off. Browse the map instead.',
        ArcadeLocationFailure.timedOut => 'Location timed out. Try Near me again.',
        _ => 'Location unavailable. Browse the map instead.',
      };
      _finish();
      return;
    }
    if (_request != token) return;
    try {
      final results = await repository.searchNearby(point, gameId: game);
      if (_request != token) return;
      matches = results.matches;
      radius = results.radiusKm;
    } catch (_) {
      if (_request != token) return;
      _offline(() => nearMe(focus, fix: point));
      _finish();
      return;
    }
    _finish();
    if (_request == token) focus(point);
  }

  void _start() {
    loading = true;
    message = null;
    retry = null;
    notifyListeners();
  }

  void _offline(VoidCallback repeat) {
    message = matches.isEmpty
        ? 'Check your connection or open Saved.'
        : 'Could not refresh. Showing previous results.';
    retry = repeat;
  }

  void _finish() {
    loading = false;
    notifyListeners();
  }

  Future<void> loadSaved() async {
    if (reading || writing) return;
    reading = true;
    readFailed = false;
    notifyListeners();
    try {
      final venues = await repository.listFavorites();
      saved = {for (final venue in venues) venue.id: venue};
    } catch (_) {
      readFailed = true;
    } finally {
      reading = false;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> toggle(ArcadeVenue venue) async {
    if (reading || readFailed || writing) return;
    writing = true;
    notifyListeners();
    try {
      if (saved.containsKey(venue.id)) {
        await repository.removeFavorite(venue.id);
        saved = {...saved}..remove(venue.id);
      } else {
        await repository.saveFavorite(venue);
        saved = {...saved, venue.id: venue};
      }
    } finally {
      writing = false;
      if (!_closed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _request++;
    super.dispose();
  }
}