# Offline Simai Preview

## Renderer contract

- Import `package:soteria_dx/engine/preview/simai_compiler.dart`. Pass the payload's `simai`, `initialBpm`, and signed `offsetMs` to `compileSimai`. It returns an immutable `PreviewTimeline` or throws `SimaiCompileError` with a stable code and zero-based UTF-16 source offset. No partial chart is returned.
- All times are signed integer microseconds. Positive offsets delay events; negative offsets preserve pre-zero events. Use `startUs` and `endUs` for seek/playback bounds, and `chartEndUs` for the end marker. Bounds include media zero and any hold or slide that outlasts the marker. `timing` provides the active tempo and grid at the opening and changes.
- `seek(t)` gives the first note with `hitUs >= t`, or `notes.length`; it does not include already active notes. `window(from, through)` returns notes intersecting the closed interval, including old hold/slide tails, ordered by hit time and then source order. For an approach animation, extend the upper bound by the renderer's lookahead. For branches and sections, filter by their own times as needed.
- `PreviewPosition` exposes region, logical index, and schematic unit-radius coordinates (`x` right, `y` down, origin at center). Button 1 is just clockwise of 12 o'clock. Center touch variants retain their logical indices but share a point. Map coordinates to the board center and radius.
- A slide has one star head and one or more branches. Each branch has timed sections with `waitFromUs`, `travelFromUs`, and `endUs`. Each section has ordered geometry legs, each with a path kind, endpoints, optional corner for `V`, and its own modifiers. An untimed chain shares the section travel interval; the renderer chooses how to distribute progress across its legs. Wi-Fi is a path kind to draw as a fan, not three independently timed notes. Exact curve and lane drawing belong to the renderer.

## Timing and limitations

- Commas advance `4 / subdivision` quarter-note beats; slot-prefix BPM/grid changes apply immediately. Compact digit runs and slashes are simultaneous. Each backtick delays subsequent notes in that group by 1/48 of the current beat without moving the next comma slot. Fractional times are accumulated before rounding to microseconds; extreme timestamps outside the supported safe-integer range are rejected.
- Beat durations use the ratio in the active tempo or the explicit duration BPM. Absolute travel seconds and explicit wait plus travel seconds are supported. Ordinary slides wait one beat (using the duration BPM when specified); subsequent timed sections have no implicit wait. A hold without a duration retains its hold type with a zero-length tail. The compiler does not impose scoring, judgement, or hardware path legality rules.
- Noncanonical forms such as mid-group timing controls, standalone bracket durations without a leg/hold, malformed branches, and unknown tokens are rejected rather than guessed. Geometry is schematic; there is no official cabinet curve, segment-speed allocation, audio, or gameplay. Successful parsing measures syntax coverage, not independent playback conformance.

## Local validation

From `mobile/`, with project dependencies resolved, run `dart tool/preview_validate.dart ../data-pipeline/output/previews.json`. Add `--strict` to exit 1 when any record is rejected. The command uses only its local input and emits aggregate counts; it does not emit record identifiers, per-record offsets, or input text.

Local export: **2,101 / 2,167 compiled (96.95%)**, 66 rejected. Each rejected record contributes only its first error.

| First error | Records |
| --- | ---: |
| `unsupportedSyntax` | 47 |
| `invalidDuration` | 7 |
| `invalidSeparator` | 6 |
| `invalidPosition` | 3 |
| `invalidSlide` | 2 |
| `invalidSubdivision` | 1 |

Compiled records contained 948,619 button taps, 110,711 button holds, 63,995 touch taps, 1,978 touch holds, and 164,812 slide heads (169,814 branches, 169,927 sections, 2,462 Wi-Fi legs). Scoped analysis and 12 synthetic tests passed; the strict corpus run returned the expected exit code 1.