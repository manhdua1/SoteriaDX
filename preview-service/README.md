# SoteriaDX Preview Service

API chỉ đọc cho bản xem trước chart, chạy trên Cloudflare Workers với Hono và D1.
Migration tạo lược đồ và bộ đếm ban đầu; không có dữ liệu chart, importer hay API ghi.

## Chạy cục bộ

Yêu cầu Node.js 22.19 trở lên. Chạy trong thư mục `preview-service/`:

```text
npm ci
npm run db:migrate:local
npm run dev
```

Wrangler có thể hỏi xác nhận khi áp dụng migration lần đầu. Sau khi chạy dev,
`http://localhost:8787/api/v1/previews/manifest` trả `200` với `{"revision":0,"charts":{}}`
nếu cơ sở dữ liệu mới. ID của binding `PREVIEW_DB` trong `wrangler.jsonc` chỉ là
giá trị giữ chỗ. Các lệnh trên không cần tài khoản Cloudflare hay secret.

```text
npm test
npm run typecheck
npm run build
```

Test chạy Worker và migration trên SQLite/D1 thật trong Miniflare với dữ liệu tổng
hợp, tách biệt với cơ sở dữ liệu cục bộ của `wrangler dev`. Lệnh `build` chỉ chạy
Wrangler dry run, xuất bundle vào `dist/` và không triển khai.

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