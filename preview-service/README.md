# SoteriaDX Preview Service

API chỉ đọc cho bản xem trước chart, chạy trên Cloudflare Workers với Hono và D1.
Migration tạo lược đồ và bộ đếm ban đầu; repo không chứa dữ liệu chart và API không cho phép ghi.

## Chạy cục bộ

Yêu cầu Node.js 22.19 trở lên. Chạy trong thư mục `preview-service/`:

```text
npm ci
npm run db:migrate:local
npm run db:seed:local
npm run dev
```

Wrangler có thể hỏi xác nhận khi áp dụng migration lần đầu. ID của binding `PREVIEW_DB`
trong `wrangler.jsonc` chỉ là giá trị giữ chỗ. Các lệnh trên không cần tài khoản Cloudflare hay secret.

Seeder chỉ đọc `../data-pipeline/output/previews.json` đã xuất sẵn trên máy; không tải dữ liệu
và không ghi lên Cloudflare. Kiểm tra toàn bộ JSON trước khi ghi vào D1 cục bộ
(`.wrangler/state/v3`). Chạy seed khi dev đã dừng. Mỗi lô ghi là một giao dịch; nếu một lô
thất bại, có thể chạy lại để tiếp tục. Chart trong tệp được thêm, cập nhật hoặc bật lại;
chart không có trong tệp được giữ nguyên. Trigger D1 cấp revision và version cục bộ,
không dùng version từ JSON. Chạy lại cùng tệp phải báo `0 changed` và giữ nguyên revision.
Không commit tệp dữ liệu hoặc thư mục trạng thái Wrangler.

Dev chỉ lắng nghe tại `127.0.0.1:8787`. Gọi `GET /api/v1/previews/manifest` và
`GET /api/v1/previews/:sheetId` (chọn một ID từ manifest) để kiểm tra `200`; gửi lại
`ETag` qua `If-None-Match` để kiểm tra `304` không có body. Nếu bỏ qua seed trên DB mới,
manifest trả `{"revision":0,"charts":{}}`. Với đúng một thiết bị Android USB đã xác thực,
kiểm tra `adb -d get-state`, rồi chạy `adb -d reverse tcp:8787 tcp:8787` để thiết bị truy cập
qua `http://127.0.0.1:8787`. Không cần cài APK cho bước này.

```text
npm test
npm run typecheck
npm run build
```

Test chạy Worker và migration trên SQLite/D1 thật trong Miniflare với dữ liệu tổng
hợp, tách biệt với cơ sở dữ liệu cục bộ của `wrangler dev`. Lệnh `build` chỉ chạy
Wrangler dry run, xuất bundle vào `dist/` và không triển khai.

## Kiểm tra trước khi xuất bản lên D1 từ xa

Chạy `npm run db:publish:remote` trong `preview-service/`. Mặc định là dry run; có thể
chỉ định rõ bằng `npm run db:publish:remote -- --dry-run`. Dùng Wrangler đã xác thực
với đúng tài khoản Cloudflare và `PREVIEW_DB` trỏ đến UUID thật trong `wrangler.jsonc`
cục bộ. D1 đích phải có sẵn migration. Không commit cấu hình thật hoặc thông tin xác thực.

Cần Flutter SDK và đã chạy `flutter pub get` trong `mobile/`. Đặt `PREVIEW_DART` thành
đường dẫn tới Dart của Flutter SDK nếu không có `dart` (`dart.exe` trên Windows, không
phải `dart.bat`) trên `PATH`. Ví dụ PowerShell:

```powershell
$env:PUB_CACHE = 'D:\PubCache'
$env:PREVIEW_DART = Join-Path $env:TEMP 'soteriadx-flutter-sdk\bin\cache\dart-sdk\bin\dart.exe'
npm run db:publish:remote
```

Publisher chỉ dùng `../data-pipeline/output/previews.json` có sẵn, kiểm tra cấu trúc
và checksum rồi gọi chính `compileSimai` của ứng dụng Flutter. Chỉ chart biên dịch
thành công mới được đưa vào kế hoạch. Lỗi tệp, lỗi tiến trình biên dịch hoặc báo cáo
không hợp lệ sẽ dừng lệnh. Dry run chỉ dùng `SELECT` để đọc ID, checksum và cờ active;
không tải nội dung lên D1 và chỉ in số lượng cùng tên/UUID đích. Chart bị loại hoặc
không có trong tệp luôn được giữ nguyên. Checksum trùng và chart đang active thì bỏ qua,
kể cả khi timestamp trong tệp đã đổi.

Chế độ ghi dành cho lần chạy được phê duyệt riêng: `npm run db:publish:remote -- --apply --confirm-db <name:uuid>`.
Giá trị xác nhận phải khớp chính xác trường `target` của dry run. Mỗi tệp SQL tạm chỉ
chứa tối đa 50 UPSERT, 512 KiB mỗi lô và 96 KiB mỗi câu; tệp được dọn khi kết thúc bình
thường hoặc có lỗi. Không có API ghi công khai, không ghi trực tiếp revision/version;
trigger D1 xử lý các giá trị đó. Kết quả áp dụng báo số hàng đã gửi trong các lô được
xác nhận và kiểm tra lại checksum/active, không phải số hàng trigger thực sự sửa.
Tránh chạy song song với tác vụ ghi khác: các trang đọc không phải một snapshot nguyên
tử. Nếu lệnh bị gián đoạn, các lô trước có thể đã hoàn tất; chạy lại dry run để đối
chiếu. Nếu tiến trình bị cưỡng chế dừng, kiểm tra và dọn thư mục tạm `soteriadx-publisher-*`.

## Hợp đồng HTTP

| Yêu cầu | Phản hồi |
| --- | --- |
| `GET /api/v1/previews/manifest` | `200`: `{revision, charts}`; `charts` ánh xạ `sheetId` sang `version` và chỉ chứa chart đang hoạt động. |
| `GET /api/v1/previews/:sheetId` | `200`: `{sheetId, simai, initialBpm, offsetMs, version, checksum, updatedAt}`. ID phải khớp `^dsht_[23456789abcdefghjkmnpqrstvwxyz]{10}$`. Sai định dạng trả `400`; không tồn tại hoặc ngừng hoạt động trả `404`. |

`initialBpm` là số dương, `offsetMs` là số nguyên có dấu tính theo mili giây,
`simai`, `checksum` và `updatedAt` là chuỗi. `revision` và `version` là số nguyên
an toàn trong JSON. Version của từng chart chỉ đổi khi chính chart đó được ghi;
không dùng version của chart khác để so sánh nội dung. Không có endpoint `/changes`.

Mỗi phản hồi `200` có `ETag` và `Cache-Control: public, no-cache`. Client lưu ETag
nguyên văn và gửi lại qua `If-None-Match`. Tag yếu, danh sách tag và `*` đều được
hỗ trợ. Nếu biểu diễn hiện tại khớp, server trả `304` không có body và giữ nguyên
hai header này. `*` không biến `400` hoặc `404` thành `304`.

## Quy tắc cho dữ liệu tương lai

- Chỉ phân phối chart đã được cấp quyền cho mục đích preview. Xác minh ID chuẩn
  từ DXRating trước khi nạp dữ liệu. Không có dữ liệu thật trong repo này.
- Tác vụ quản trị trong tương lai chỉ ghi vào `chart_previews`, không ghi trực
  tiếp vào `preview_state` hoặc `active_preview_versions`. Trigger cập nhật chúng
  trong cùng giao dịch. Không đổi `sheet_id` tại chỗ; ID mới cần bản ghi mới.
- Cập nhật `simai`, BPM, offset, checksum và thời điểm UTC (`updated_at`, RFC 3339)
  một cách nhất quán trong cùng lần ghi. Trước khi nhập dữ liệu thật, quy định
  cách chuẩn hóa payload và tính checksum; Worker chỉ trả giá trị đã lưu.
- Insert, update và delete đều tăng revision. Tắt, bật lại hay chèn lại một ID
  không tái sử dụng version cũ. Client dùng manifest mới để loại các chart bị gỡ
  khỏi cache. Worker không đọc `simai` để tạo manifest hoặc trả `304`.
- Không đặt lại bộ đếm trên cùng URL công khai. Nếu phục hồi bản sao cũ, thay DB
  hoặc thay đổi cách biểu diễn JSON, hãy đổi namespace ETag trước khi phục vụ
  lại để tránh trùng tag với dữ liệu đã được cache.
- Manifest là snapshot đầy đủ, không phân trang. Trước khi nạp dữ liệu lớn,
  kiểm tra kích thước kết quả, giới hạn D1 và chi phí đọc; chưa kiểm thử production.