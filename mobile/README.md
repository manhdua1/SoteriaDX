# SoteriaDX Mobile

Flutter app for browsing maimai DX and Standard charts on Android and iOS.
From `mobile/`, run `flutter pub get` and `flutter run` with a configured device
or simulator.

## Chart Explorer

- Songs opens by default. Home, Play, Progress, and Profile preview planned
  features. Switching tabs preserves Songs search and filters.
- Results update as you type a title, artist, or alias, and clearing the search
  immediately restores results under the current filters. The clear button is
  available only when the search has text. Only the focus outline and clear
  icon animate, and they skip animation when reduced motion is enabled.
- Filters default to International and Expert, Master, and Re:MASTER. Select
  multiple difficulties to match any of them, or choose All in the Difficulty
  section to remove that restriction.
  Chart type, level, version, inclusive internal-level bounds, and every selected
  skill tag must match the same chart. Reset restores the filter defaults.
- International, Japan, and China use their regional chart levels and versions.
  All in the Server section shows canonical entries, even if a chart is not
  listed on a regional server.
- Tap a chart to open scrollable details with genre, artist, BPM, designer,
  version, regional availability (JP, INTL, USA, CN), unlock status, note
  counts, and skill tags. A heart favorites the entire song, and the header
  heart shows only favorites.
- Achievement-to-rating milestones are calculated offline from the selected
  server's effective internal level (the canonical level in All). Each row
  shows the achievement threshold for that rank and the per-chart rating at
  that threshold: round down `internal level * (achievement percent / 100) *
  rank coefficient`. These are not personal scores or total player rating.
  Missing metadata or an unavailable internal level is shown as `Unknown`;
  known unavailability is distinct from unknown regional availability.
- The first catalog download needs a connection. Saved SQLite charts and
  favorites remain available offline; failed downloads show a Retry action.
  Cover artwork may be unavailable offline.
- Upgrading an older SQLite cache keeps charts and favorites intact. The
  migration clears the cached ETag so the next successful online refresh
  downloads a full snapshot to fill in the new metadata. Until then, fields
  not present in the old cache remain `Unknown`.

## Verification

From `mobile/`, run `flutter test` for the offline repository and Chart Explorer
tests, and `flutter analyze` for static checks. The widget tests use a local
fixture to check filters, immediate search updates and reduced-motion controls,
favorites, tab state, retry, and scrollable chart details at phone and wide
viewport sizes.

Run `flutter test --concurrency=1 --dart-define=LIVE_CATALOG=true` with network
access to also import the upstream catalog into temporary SQLite storage and
verify its conditional ETag refresh. `flutter build apk --debug` builds the
Android APK without installing it.
