import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:soteria_dx/data/services/arcade_json.dart';
import 'package:soteria_dx/domain/models/arcade.dart';
import 'package:soteria_dx/ui/arcade_model.dart';

import 'arcade_fixture.dart';

ArcadeBounds hcmc() => ArcadeBounds(south: 10.5, north: 11, west: 106.4, east: 106.95);

void main() {
  test('game switch clears previous results and ignores stale success and failure', () async {
    final fixture = ArcadeFixture();
    final model = ArcadeModel(fixture.repository(), fixture);
    addTearDown(model.dispose);
    await model.search(hcmc());
    expect(model.matches.single.venue.name, 'Saigon Arcade');

    final oldSuccess = Completer<ArcadeJson>();
    final oldFailure = Completer<ArcadeJson>();
    final newGame = Completer<ArcadeJson>();
    final responses = [oldFailure, oldSuccess, newGame].iterator;
    fixture.venues = (_, _) {
      responses.moveNext();
      return responses.current.future;
    };
    final failure = model.search(hcmc());
    final success = model.search(hcmc());
    final switched = model.search(hcmc(), gameId: 'chunithm');
    expect(model.game, 'chunithm');
    expect(model.matches, isEmpty);
    expect(model.loading, isTrue);

    oldFailure.completeError(StateError('offline'));
    await failure;
    expect(model.loading, isTrue);
    expect(model.message, isNull);
    expect(model.retry, isNull);

    newGame.complete(arcadeItems(name: 'New game venue'));
    await switched;
    oldSuccess.complete(arcadeItems(name: 'Old game venue'));
    await success;
    expect(model.matches.single.venue.name, 'New game venue');
    expect(model.matches.single.installations.single.gameId, 'chunithm');
    expect(model.loading, isFalse);
  });

  test('switching game supersedes both pending GPS and in-flight nearby results', () async {
    final fixture = ArcadeFixture();
    final model = ArcadeModel(fixture.repository(), fixture);
    addTearDown(model.dispose);
    final fix = Completer<ArcadePoint>();
    final point = ArcadePoint(10.7769, 106.7009);
    fixture.location = () => fix.future;
    final focused = <ArcadePoint>[];

    final locating = model.nearMe(focused.add);
    await model.search(hcmc(), gameId: 'chunithm');
    fix.complete(point);
    await locating;
    expect(fixture.viewportCalls.map((call) => call.gameId), ['chunithm']);

    final results = Completer<ArcadeJson>();
    fixture.venues = (_, game) => game == 'chunithm'
        ? results.future : Future.value(arcadeItems(name: 'Latest viewport'));
    final searching = model.nearMe(focused.add, fix: point);
    expect(fixture.viewportCalls.last.gameId, 'chunithm');
    await model.search(hcmc(), gameId: 'maimai');
    results.complete(arcadeItems(name: 'Stale nearby'));
    await searching;
    expect(model.matches.single.venue.name, 'Latest viewport');
    expect(model.radius, isNull);
    expect(focused, isEmpty);
  });

  test('nearby network retry uses the existing fix and replaces stale viewport data', () async {
    final fixture = ArcadeFixture();
    final model = ArcadeModel(fixture.repository(), fixture);
    addTearDown(model.dispose);
    await model.search(hcmc());
    final point = ArcadePoint(10.7769, 106.7009);
    fixture.location = () async => point;
    final focused = Completer<ArcadePoint>();

    fixture.offline = true;
    await model.nearMe(focused.complete);
    expect(model.message, 'Could not refresh. Showing previous results.');
    expect(model.matches.single.distanceKm, isNull);
    expect(focused.isCompleted, isFalse);

    fixture.offline = false;
    model.retry!();
    expect(await focused.future, same(point));
    expect(fixture.locationCalls, 1);
    expect(model.radius, 10);
    expect(model.matches.single.distanceKm, 0);
    expect(model.retry, isNull);
    expect(model.message, isNull);
  });
}