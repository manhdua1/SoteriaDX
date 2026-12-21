# SoteriaDX Mobile

Flutter app for browsing maimai DX and Standard charts on Android and iOS.
From `mobile/`, run `flutter pub get` and `flutter run` with a configured device
or simulator.

## Chart Explorer

- International is the default. Regional views use that server's chart levels
  and versions; All shows canonical entries, including charts unlisted by a
  regional server.
- Search by title, artist, or alias. Difficulty, chart type, level, version,
  inclusive internal-level bounds, and all selected skill tags must match the
  same chart.
- Tap a chart for its version, note counts, and skill tags. A heart favorites the
  entire song, and the header heart shows only favorites.
- The first catalog download needs a connection. Saved SQLite charts and
  favorites remain available offline; failed downloads show a Retry action.
  Cover artwork may be unavailable offline.

## Verification

From `mobile/`, run `flutter test` for the offline repository and Chart Explorer
tests, and `flutter analyze` for static checks. The widget tests use a local
fixture to check compact filters, alias search, clearing an empty search,
favorites, chart details, and retry with a saved catalog.

Run `flutter test --dart-define=LIVE_CATALOG=true test/catalog_repository_test.dart`
with network access to import the upstream catalog into temporary SQLite storage
and verify its conditional ETag refresh.
