import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:soteria_dx/data/services/arcade_directions.dart';
import 'package:soteria_dx/domain/models/arcade.dart';
import 'package:soteria_dx/ui/arcade_map.dart';
import 'package:soteria_dx/ui/arcade_venues.dart';
import 'package:soteria_dx/ui/navigation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'arcade_fixture.dart';

void compactPhone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 560);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

ArcadeMap mapFor(ArcadeFixture fixture, {ArcadeDirections? directions}) => ArcadeMap(
  repository: fixture.repository(),
  location: fixture,
  directions: directions,
  tileLayer: const SizedBox.shrink(),
);

Finder venueRow(String name) => find.widgetWithText(ListTile, name);

void main() {
  testWidgets('Profile opens the map lazily; HCMC loads without GPS and panning waits for search',
      (tester) async {
    compactPhone(tester);
    final fixture = ArcadeFixture();
    var builds = 0;
    await tester.pumpWidget(MaterialApp(home: AppNavigation(
      songs: const Text('Songs content'),
      arcadeBuilder: (_) {
        builds++;
        return mapFor(fixture);
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('Songs content'), findsOneWidget);
    expect(find.text('Arcade Map'), findsNothing);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Profile'));
    await tester.pumpAndSettle();
    expect(builds, 0);
    expect(fixture.gamesCalls, 0);
    expect(fixture.savedReads, 0);
    expect(fixture.viewportCalls, isEmpty);

    await tester.tap(find.text('Arcade Map'));
    await tester.pumpAndSettle();
    expect(builds, 1);
    expect(fixture.gamesCalls, 1);
    expect(fixture.savedReads, 1);
    final initial = fixture.viewportCalls.single;
    expect(initial.gameId, 'maimai');
    expect(initial.bounds.contains(ArcadePoint(10.7769, 106.7009)), isTrue);
    expect((initial.bounds.west + initial.bounds.east) / 2, closeTo(106.7009, .001));
    expect(fixture.locationCalls, 0);
    expect(venueRow('Saigon Arcade'), findsOneWidget);

    await tester.drag(find.byType(FlutterMap), const Offset(115, 0));
    await tester.pumpAndSettle();
    expect(fixture.viewportCalls, hasLength(1));
    await tester.tap(find.text('Search this area'));
    await tester.pumpAndSettle();
    expect(fixture.viewportCalls, hasLength(2));
    final panned = fixture.viewportCalls.last.bounds;
    expect(panned.west, lessThan(initial.bounds.west));
    expect(panned.east, lessThan(initial.bounds.east));
    expect(fixture.locationCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('game picker searches the viewport; Near me handles denial and shows nearby distance',
      (tester) async {
    compactPhone(tester);
    final fixture = ArcadeFixture();
    await tester.pumpWidget(MaterialApp(home: mapFor(fixture)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CHUNITHM').last);
    await tester.pumpAndSettle();
    expect(fixture.viewportCalls.map((call) => call.gameId), ['maimai', 'chunithm']);
    expect(fixture.viewportCalls.last.bounds.west, fixture.viewportCalls.first.bounds.west);

    await tester.tap(find.text('Near me'));
    await tester.pumpAndSettle();
    expect(find.text('Location denied. Browse the map instead.'), findsOneWidget);
    expect(venueRow('Saigon Arcade'), findsOneWidget);
    expect(fixture.locationCalls, 1);
    expect(fixture.viewportCalls, hasLength(2));

    fixture.location = () async => ArcadePoint(10.7769, 106.7109);
    await tester.tap(find.text('Near me'));
    await tester.pumpAndSettle();
    expect(fixture.locationCalls, 2);
    expect(fixture.viewportCalls, hasLength(3));
    expect(fixture.viewportCalls.last.gameId, 'chunithm');
    expect(find.text('Within 10 km \u00b7 Straight-line \u00b7 1'), findsOneWidget);
    expect(find.text('1.1 km'), findsOneWidget);
    expect(find.textContaining('Location denied'), findsNothing);
    final camera = tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!.camera;
    expect(camera.center.longitude, closeTo(106.7109, .0001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('details report observations, launch directions and reopen full Saved snapshots offline',
      (tester) async {
    compactPhone(tester);
    final fixture = ArcadeFixture();
    final launches = <(Uri, LaunchMode)>[];
    final directions = ArcadeDirections(launch: (uri, mode) async {
      launches.add((uri, mode));
      return mode == LaunchMode.externalApplication;
    });
    await tester.pumpWidget(MaterialApp(home: mapFor(fixture, directions: directions)));
    await tester.pumpAndSettle();
    await tester.tap(venueRow('Saigon Arcade'));
    await tester.pumpAndSettle();
    expect(find.text('Reports are not live.'), findsOneWidget);
    expect(find.text('Reported status: online'), findsOneWidget);
    final local = DateTime.utc(2026, 1, 31, 12, 58, 26).toLocal().toString().split('.').first;
    expect(find.text('Last observed: $local (local)'), findsOneWidget);
    expect(find.text('CHUNITHM'), findsNothing);

    await tester.tap(find.text('Google Maps directions'));
    await tester.pumpAndSettle();
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1', 'destination': '10.7769,106.7009',
    });
    expect(launches, [
      (uri, LaunchMode.externalNonBrowserApplication),
      (uri, LaunchMode.externalApplication),
    ]);

    await tester.tap(find.byTooltip('Save arcade'));
    await tester.pumpAndSettle();
    expect(fixture.saved.values.single.installations, hasLength(2));
    expect(find.byTooltip('Remove from Saved'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    fixture.offline = true;
    await tester.pumpWidget(MaterialApp(home: mapFor(fixture)));
    await tester.pumpAndSettle();
    expect(find.text('Check your connection or open Saved.'), findsOneWidget);
    final queryCount = fixture.viewportCalls.length;
    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    await tester.tap(venueRow('Saigon Arcade'));
    await tester.pumpAndSettle();
    final unknownObservation = find.text('Last observed: Unknown');
    await tester.scrollUntilVisible(
      unknownObservation,
      100,
      scrollable: find.descendant(
        of: find.byType(VenueDetails),
        matching: find.byType(Scrollable),
      ).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('CHUNITHM'), findsOneWidget);
    expect(unknownObservation.hitTestable(), findsOneWidget);
    expect(fixture.viewportCalls, hasLength(queryCount));
    expect(fixture.locationCalls, 0);
    expect(tester.takeException(), isNull);
  });
}