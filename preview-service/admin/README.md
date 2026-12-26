# Preview Admin (Node only)

Run from `preview-service/` with Node 22.19+ and `npm ci`. This server is not part of the public Worker. Do not reverse-proxy or forward its ports.

| Command | URL | Database |
| --- | --- | --- |
| `npm run admin` | `http://127.0.0.1:8789/` | Existing migrated local D1. Run `npm run db:migrate:local` if needed and stop other local Wrangler processes first. |
| `npm run admin -- --test` | `http://127.0.0.1:8791/` | Empty, migrated, disposable D1 and the synthetic demo catalog. Resets on restart; no production credentials or network catalog lookup. |
| `npm run admin -- --production` | `http://127.0.0.1:8790/` | Fixed `PREVIEW_DB` name/UUID from local `wrangler.jsonc`. Uses installed Wrangler and its existing authentication; no migration or mutation at startup. |

Set `PREVIEW_ADMIN_PORT` to override the port. Use `127.0.0.1`, not `localhost`. For mutations that compile Simai, run `flutter pub get` in `mobile/` first and have Dart on `PATH` or set `PREVIEW_DART` to its executable. For the Windows SDK at `$env:TEMP\soteriadx-flutter-sdk`, add its `bin` directory to `PATH` for Flutter and point `PREVIEW_DART` at `$env:TEMP\soteriadx-flutter-sdk\bin\cache\dart-sdk\bin\dart.exe`. Use `PUB_CACHE=D:\PubCache` in this workspace. `npm run test:admin` uses the real compiler, disposable D1 and mocked Wrangler; it never contacts Production.

## UI files

Hard UI owns `admin/public/index.html`, `admin/public/app.js`, and `admin/public/styles.css`. The Node server exposes exactly `/` (also `/index.html`), `/app.js` and `/styles.css`. Missing files return `404 asset_missing`. Use external same-origin script and stylesheets: CSP blocks inline scripts/styles, framing and third-party requests. Render catalog and Simai as text, not HTML.

## JSON API

All URLs are same-origin. For every `POST` and `PUT`, send `Content-Type: application/json` and `X-CSRF-Token` from `GET /api/session`. Browser fetch supplies `Origin` on writes; non-browser clients must send the exact server origin. There is no CORS. Do not persist tokens.

| Method and path | Body | Successful response |
| --- | --- | --- |
| `GET /api/session` | None | `200 { mode, target, csrfToken, confirmationTtlMs }` |
| `GET /api/charts` | None | `200 { catalogSource, records, unassigned }` |
| `GET /api/charts/:sheetId` | None | `200 { record }` with `simai` |
| `POST /api/charts` | `{ sheetId, simai, initialBpm, offsetMs }` | `201 { record }`, initially active |
| `PUT /api/charts/:sheetId` | `{ version, simai, initialBpm, offsetMs }` | `200 { record }`, keeps current visibility |
| `POST /api/charts/:sheetId/hide` | `{ version }` | `200 { record }`, now hidden |
| `POST /api/charts/:sheetId/restore` | `{ version }` | `200 { record }`, revalidated and active |
| `POST /api/confirm` (Production only) | `{ operation, sheetId, body }` | `200 { confirmationToken, expiresAt, target }` |

- Session `mode` is `local`, `test`, or `production`. `target` identifies the DB. `confirmationTtlMs` is `60000` in Production and `null` otherwise.
- A list record has `sheetId`, `initialBpm`, `offsetMs`, `checksum`, `updatedAt` (ISO UTC), `active` (boolean), `version` (opaque string, not the public Worker's numeric version), and `metadata` (object or `null`). Detail and mutation responses add `simai`. The list includes active and hidden records. There is no hard delete or ID change.
- Metadata and `unassigned` items have `{ sheetId, title, artist, difficulty, type, level }`. `type` is `dx` or `std`; `level` is a display string or `null`. `catalogSource` is `cache`, `public` or `unavailable`. Search this lightweight response client-side by ID or metadata, including `unassigned` for creation. Hidden IDs are assigned. Manual valid IDs work even when metadata is unavailable. The server uses `../data-pipeline/state/dxdata.json` if available, otherwise the fixed public DXRating endpoint; restart to reload a successful snapshot.
- `initialBpm` must match the opening BPM. `offsetMs` is a signed integer in milliseconds. Simai is limited to 40 KiB of UTF-8 text and normalized before saving. Test with `dsht_2222222222`, Simai `(120){4}1,2,E`, BPM `120`, offset `0`.
- Error envelopes are `{ error: { code, message } }`. `409 conflict` means reload and review again; `422` means invalid input or compiler rejection; `403` means an origin/CSRF/confirmation check failed. `503` from Production can mean a write's outcome is unknown: reload the chart before doing anything else.

## Production confirmation flow

Show the operator the target, operation and chart (including changes), and wait for explicit approval in the UI. Then request `/api/confirm` with `operation` equal to `create`, `update`, `hide`, or `restore`; `body` is the exact mutation JSON object from the table. Send the mutation with that same body and the additional `X-Production-Confirmation` header. Expiration is Unix milliseconds; tokens are bound to the target, operation, sheet ID and body, and are consumed on use even if the write does not succeed. Editing the pending form or retrying requires fresh confirmation. The server enforces tokens; the UI owns the operator review step.

Production writes use Wrangler's single-statement SQL file import and readback, so they are slower than local writes and may briefly interrupt D1 queries. Do not run the bulk publisher concurrently with admin work: it may reactivate or overwrite admin changes. The admin edits D1 only, not the pipeline source/export. If the process is forcibly stopped, clean up leftover private `soteriadx-admin-*` directories in the OS temp folder.