# SoteriaDX Mobile

Android and iOS scaffold for the Chart Explorer MVP. `lib/main.dart` is the
unmodified Flutter template; Chart Explorer is not wired into a screen yet.

## Chart Explorer Integration

- Open `CatalogRepository.open()` after initializing Flutter bindings. It opens
	the local SQLite file in application support without contacting the API.
- Render `query()` and `options()` immediately. Use `hasSnapshot` to distinguish
	a cold start from an empty result. Start `refresh()` independently, then
	reload pages and options on `updated`. On `failed`, keep rendering cached
	rows; `notModified` leaves SQLite untouched. Call `close()` on disposal.
- `CatalogFilter` defaults to International. JP, International, and CN include
	only charts explicitly listed for that server and use that server's effective
	level, internal level, and chart version. All returns one canonical record per
	chart, including unlisted charts. Only DX and Standard are in scope.
- Text search matches case-insensitive title, artist, or alias substrings.
	Filters combine with AND, including all selected tag IDs; internal bounds are
	inclusive. `options(server: ...)` returns server-wide options, independently
	of active filters. Pages default to 50 charts (maximum 200), ordered by
	case-folded title and chart ID. Reset offset when filters or the snapshot change.
- Rows expose chart and song IDs, `imageName` for lazy cover loading, note counts
	(null when unavailable), and English skill tags. `setFavorite(songId, bool)`
	affects every chart of that song and persists independently of refreshes.

## Verification

From `mobile/`, run `flutter test test/catalog_repository_test.dart` for the
offline fixture tests. Add `--dart-define=LIVE_CATALOG=true` to also import the
current upstream catalog into a temporary SQLite database and check its ETag.
