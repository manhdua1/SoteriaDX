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

## Chart Preview

Open a chart's details and tap **Chart preview** on an Expert, Master, or
Re:MASTER chart. The app requests the preview only when opened. The viewer is
silent: it does not play or sync to the song. The board draws 61 user-supplied
Visual Maimai Classic (经典) PNGs from `assets/classic/` alongside 11 original
MajdataPlay guides from `assets/preview/` for approach arcs, simultaneous
notes and hold ends. Vector rendering remains available during loading or
if decoding fails. The Flutter renderer controls placement,
slide paths, and playback; it does not run the Unity scene.
Classic button HOLDs grow to a 1.22 by 1.42 base on a 4.8-unit judgment
radius before the tail extends. TOUCH HOLDs use separate artwork and sizing.

**Playback** changes timeline speed. **TAP** and **TOUCH** note speeds independently control how early their
notes appear, from 1.00 to 10.00 in 0.25 steps (both default to 6.00). TAP
notes grow at their spawn point before traveling outward. TOUCH notes grow
in place before their petals close. At note speeds 6.00, 7.50, and 10.00,
travel or petal closure takes about 350, 289, and 224 ms of chart time,
respectively. At the default **Appear** setting (1.00x), the preceding growth
takes about 369, 305, and 237 ms, respectively. **Appear** scales growth for
both note types from 0.25x to 1.50x without changing travel or closure time.
These timings are a community approximation based on
[MajdataPlay's `GamePlayManager.cs` (`dev`)](https://github.com/TeamMajdata/MajdataPlay/blob/dev/Assets/Scripts/Scenes/Game/GamePlayManager.cs#L880-L892),
not an official arcade calibration.

Playback starts about 3.11 seconds before the chart's start to accommodate
the slowest note speed and longest growth. Tuning does not move the current
playhead or change the seek range. The density strip shows where notes are
concentrated; scrub below it or use the 0.1- and 5-second jumps. The board HUD
updates BPM, total hit events, and BREAK hit events at the current position.

Leaving the app pauses playback. A previously cached preview can be shown
with a stale warning if the service is temporarily unreachable; uncached
charts need the service. Not all charts have a preview, and unsupported Simai
cannot be played.

### Local Worker over Android USB (Debug Only)

1. With Node.js 22.19 or later, run `npm ci`, `npm run db:migrate:local`, and
  `npm run db:seed:local` in `preview-service/`. Seeding requires a local
  `data-pipeline/output/previews.json` with authorized preview data and a
  stopped dev server. See `preview-service/README.md` for details.
2. Run `npm run dev` in `preview-service/` and leave it running. On the host,
  check that `GET http://127.0.0.1:8787/api/v1/previews/manifest` returns HTTP
  200 and a nonempty `charts` map. An unseeded DB can return an empty map.
3. Connect one Android device with USB debugging enabled and accept its
  authorization prompt. With Android SDK Platform-Tools on `PATH`, check
  that `adb -d get-state` reports `device`, then run
  `adb -d reverse tcp:8787 tcp:8787`. This maps the phone's loopback port to
  the host Worker without exposing it to the LAN. Reapply after reconnecting
  if needed; remove with `adb -d reverse --remove tcp:8787` when finished.
4. Open an Android debug build and select a chart whose sheet ID is in the
  manifest. The debug build defaults to `http://127.0.0.1:8787`; building
  with `flutter build apk --debug` does not install it, and `adb reverse`
  does not install or launch anything. The first catalog import still
  needs network access independently of the Worker.

The USB loopback setup is Android debug only. Non-debug builds do not default
to the local Worker and require an HTTPS origin via `PREVIEW_BASE_URL` at
build time to load previews. The local setup does not deploy a production API
or verify iOS behavior.

## Arcade Map

- Open **Profile > Arcade Map** to search the initial Ho Chi Minh City view
  for maimai DX. Browsing does not request location. Pan or zoom anywhere,
  then tap **Search this area**; changing games searches the current view.
- **Near me** requests location only when tapped. Nearby results show
  straight-line distances, searching 10, 50, then 100 km until matches are
  found. If location is denied or unavailable, you can still browse manually.
- Tap a marker or result for venue details and Google Maps directions. Status
  and observation times are reports, not live availability. The heart saves a
  venue snapshot, including all games at that venue, for offline access via
  **Saved**. Live searches, map tiles, and external directions may need network
  access. Venue data is from DXRating; map tiles are from OpenStreetMap.

## Verification

From `mobile/`, run `flutter test --concurrency=1` for offline tests and
`flutter analyze` for static checks. Widget tests use local fixtures for Chart
Explorer flows and fake arcade API, location, favorites, tiles, and directions
for Arcade Map flows, including compact phone layouts. Preview widget tests
exercise the route from chart details, loading and retry, playback controls,
background pause, independent note speeds and appearance, fixed seek bounds,
seek-driven HUD and density, and compact portrait and landscape layouts.
Painter tests cover TAP and TOUCH approach timing and slide motion across
unequal path segments. Outer arcs follow the judgment line. Central `p`/`q`
and side `pp`/`qq` loops use tangent entry and exit, following the
[Majdata track rules](https://docs.majdata.net/en/majsimai/slidecode/tracks).
Side-circle dimensions are estimated from the reference diagram. Geometry tests
check full turns, extra turns, and mirrored paths. The `7s3` zigzag bends
through the lower left first; `7z3` mirrors it. Slide rails use EACH colors
for branches that start moving together, not for a TAP paired with the head.
BREAK styling takes precedence.

With a seeded local Worker running, set `PREVIEW_SMOKE_CHART_ID` in the test
process environment to a playable sheet ID from the manifest before running
the same test command. This enables the normally skipped desktop integration
test for a cold fetch, conditional reload, and simulated offline cache reuse.

Run `flutter test --concurrency=1 --dart-define=LIVE_CATALOG=true` with network
access to also import the upstream catalog into temporary SQLite storage and
verify its conditional ETag refresh. Set `SOTERIADX_LIVE_ARCADES=1` in the test
process environment to also check live DXRating games and the Ho Chi Minh City
venue query. `flutter build apk --debug` builds the Android APK without
installing it.
