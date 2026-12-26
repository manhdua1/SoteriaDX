# Preview Admin

## Bắt đầu nhanh

Trong `preview-service/`, dùng Node 22.19 trở lên và chạy `npm ci`. Admin chỉ chạy trên máy của bạn, không thuộc Worker công khai. Không chuyển tiếp cổng hoặc đặt sau reverse proxy.

| Lệnh | Địa chỉ | Cơ sở dữ liệu |
| --- | --- | --- |
| `npm run admin -- --test` | `http://127.0.0.1:8791/` | D1 tạm, ban đầu trống, dùng danh mục mẫu. Dữ liệu mất khi khởi động lại. Không cần đăng nhập Cloudflare hoặc tải danh mục qua mạng. |
| `npm run admin` | `http://127.0.0.1:8789/` | D1 cục bộ có sẵn. Dừng các tiến trình Wrangler cục bộ khác; chạy `npm run db:migrate:local` nếu chưa tạo bảng. |
| `npm run admin -- --production` | `http://127.0.0.1:8790/` | D1 thật theo tên và UUID của `PREVIEW_DB` trong `wrangler.jsonc`. Dùng phiên đăng nhập Wrangler hiện có; không ghi dữ liệu khi khởi động. |

1. Bắt đầu ở chế độ Test. Dùng `127.0.0.1`, không dùng `localhost`. Nếu cổng bị trùng, đặt `PREVIEW_ADMIN_PORT`.
2. Để lưu hoặc khôi phục chart, chạy `flutter pub get` trong `mobile/`. Đặt Dart trong `PATH` hoặc trỏ `PREVIEW_DART` đến tệp thực thi. Với SDK Windows tại `$env:TEMP\soteriadx-flutter-sdk`, thêm thư mục `bin` vào `PATH` và đặt `PREVIEW_DART` thành `$env:TEMP\soteriadx-flutter-sdk\bin\cache\dart-sdk\bin\dart.exe`. Workspace này dùng `PUB_CACHE=D:\PubCache`.
3. Chọn **Thêm chart**, tìm sheet chưa gán hoặc nhập Sheet ID. Thử `dsht_2222222222` với Simai `(120){4}1,2,E`, BPM mở đầu `120`, offset `0` ms. Danh sách chưa gán chỉ hiện DX/STD Expert, Master và Re:MASTER. Nhập ID thủ công không bỏ qua kiểm tra với sheet đã biết trong danh mục.
4. Mở chart có sẵn để xem, sửa hoặc ẩn. Chart đã ẩn vẫn có trong thư viện; sheet không đủ điều kiện không thể khôi phục. Khi ghi vào Production, kiểm tra đúng cơ sở dữ liệu, sheet và thay đổi trước khi xác nhận. Nếu lỗi `503`, tải lại chart để kiểm tra kết quả trước khi thử lại.

`npm run test:admin` dùng trình biên dịch thật, D1 tạm và Wrangler giả lập; không kết nối Production.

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
- Metadata and `unassigned` items have `{ sheetId, title, artist, difficulty, type, level }`. `type` is `dx` or `std`; `level` is a display string or `null`. `catalogSource` is `cache`, `public` or `unavailable`. `unassigned` contains only eligible DX/STD Expert, Master and Re:MASTER sheets; hidden IDs are assigned. Known ineligible IDs return `422 ineligible_sheet` on create and restore, including Production confirmation. Existing records remain readable and can be hidden. Valid IDs unknown to the catalog can still be entered manually. The server uses `../data-pipeline/state/dxdata.json` if available, otherwise the fixed public DXRating endpoint; restart to reload a successful snapshot.
- `initialBpm` must match the opening BPM. `offsetMs` is a signed integer in milliseconds. Simai is limited to 40 KiB of UTF-8 text and normalized before saving. Test with `dsht_2222222222`, Simai `(120){4}1,2,E`, BPM `120`, offset `0`.
- Error envelopes are `{ error: { code, message } }`. `409 conflict` means reload and review again; `422` means invalid input or compiler rejection; `403` means an origin/CSRF/confirmation check failed. `503` from Production can mean a write's outcome is unknown: reload the chart before doing anything else.

## Production confirmation flow

Show the operator the target, operation and chart (including changes), and wait for explicit approval in the UI. Then request `/api/confirm` with `operation` equal to `create`, `update`, `hide`, or `restore`; `body` is the exact mutation JSON object from the table. Send the mutation with that same body and the additional `X-Production-Confirmation` header. Expiration is Unix milliseconds; tokens are bound to the target, operation, sheet ID and body, and are consumed on use even if the write does not succeed. Editing the pending form or retrying requires fresh confirmation. The server enforces tokens; the UI owns the operator review step.

Production writes use Wrangler's single-statement SQL file import and readback, so they are slower than local writes and may briefly interrupt D1 queries. Do not run the bulk publisher concurrently with admin work: it may reactivate or overwrite admin changes. The admin edits D1 only, not the pipeline source/export. If the process is forcibly stopped, clean up leftover private `soteriadx-admin-*` directories in the OS temp folder.