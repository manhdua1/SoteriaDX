# Kiểm thử SoteriaDX Preview Service bằng Bruno

Collection chỉ gửi `GET`, không cần thông tin xác thực và không ghi vào D1.
Các script không in nội dung phản hồi. Nếu xuất báo cáo từ CLI, thêm
`--reporter-skip-response-body` để không đưa nội dung chart vào báo cáo.

## Bruno Desktop

1. Chọn **Open Collection** và mở thư mục `preview-service/bruno` chứa `bruno.json`.
2. Chọn `Production` (`https://soteriadx-preview-service.manhdua.workers.dev`) hoặc
   `Local` (`http://127.0.0.1:8787`). Với `Local`, dùng Worker đang chạy cùng D1 đã có schema.
3. Mở **Collection Runner**, chọn cả sáu request và chạy theo thứ tự `01`–`06`.
   Không chạy riêng request phụ thuộc khi chưa lấy manifest hoặc preview trong cùng môi trường.
4. Để chọn chart cụ thể, đặt `sheetId` trong môi trường đã chọn rồi chạy lại cả collection.
   Để trống để tự chọn sheet đầu tiên. Giá trị nhập tay phải có trong manifest hiện tại.

## Bruno CLI

Chạy từ thư mục gốc của repo. `npx` không cần cài Bruno toàn cục; đã kiểm tra với CLI `4.4.0`.

```sh
cd preview-service/bruno
npx --yes @usebruno/cli run --env Production
npx --yes @usebruno/cli run --env Local
```

Nếu cần chọn một chart, thêm `--env-var sheetId=<ID-trong-manifest>` vào lệnh `run`
(thay toàn bộ phần `<ID-trong-manifest>` bằng ID thật, không giữ dấu `<` và `>`).

## Đọc kết quả

| Bước | Kết quả mong đợi |
| --- | --- |
| 01 | `200` JSON đúng schema, lưu nguyên ETag (kể cả dấu ngoặc kép) và chọn sheet từ manifest. |
| 02 | `304`, không có body, ETag không đổi khi gửi lại qua `If-None-Match`. |
| 03 | `200` JSON đúng schema, ID và version khớp manifest; lưu ETag của preview. |
| 04 | `304`, không có body, ETag của preview không đổi. |
| 05 | ID sai định dạng trả `400` với `Cache-Control: no-store`. |
| 06 | ID đúng định dạng nhưng vắng trong manifest trả `404` với `Cache-Control: no-store`. |

- Manifest hợp lệ nhưng `charts` rỗng và không đặt `sheetId`: bước `03`–`04` hiển thị **Skipped**,
  không gửi HTTP. Kết quả đạt gồm **4 request, 9 test**, chưa xác nhận luồng preview.
- Manifest có dữ liệu: kết quả đạt gồm **6 request, 14 test** khi tự chọn sheet,
  hoặc **15 test** khi chọn `sheetId` hợp lệ. ID nhập tay không có trong manifest làm test thất bại.
- Manifest `500` không phải manifest rỗng: kiểm tra Worker/D1 trước khi chạy lại.
  Nếu môi trường đổi dữ liệu trong lúc chạy, hãy chạy lại để lấy manifest và ETag mới.