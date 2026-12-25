# Pipeline preview cục bộ

CLI tạo bản xuất preview từ chart do bạn cung cấp. Cần Python 3.11+ với SQLite
3.37+ (`STRICT`); chỉ dùng thư viện chuẩn. Chạy từ `data-pipeline/`. Pipeline
không tải nhạc, chart hay ảnh, không crawl, không ghi lên Cloudflare và không
triển khai dịch vụ. Chỉ dùng dữ liệu bạn có quyền xử lý; không commit dữ liệu thật.

## Chạy thử

Demo chỉ dùng metadata giả và lưới nhịp trống tự tạo, không có nốt nhạc. State
và bản xuất của demo tách riêng, đều được Git bỏ qua.

```powershell
python pipeline.py --input demo/input --catalog demo/dxdata.json --state demo-state/previews.sqlite --output demo-output
python -m unittest -v
```

Nếu Python không có trên `PATH` nhưng đã được cài bằng `uv`, thay `python` bằng
`uv run --no-project --offline --python 3.13 python`. Demo sạch tạo 3 preview và
1 mục `missing_metadata` do cố ý bỏ kiểu chart. Các mẫu BASIC và ADVANCED
không được nhập. Lần chạy tiếp theo giữ nguyên revision và version, báo 3 mục
`unchanged`.

## Dữ liệu đầu vào

Đặt các tệp riêng trong `input/`. CLI đọc đệ quy `maidata.txt` và `*.json` UTF-8
(chấp nhận BOM), không đi theo liên kết thư mục. Không đặt JSON không liên quan
trong thư mục này; tệp catalog được chọn qua `--catalog` sẽ tự động được bỏ qua
khi quét. Mặc định SQLite ở `state/previews.sqlite`, bản xuất ở `output/`.

```powershell
python pipeline.py --catalog input/dxdata.json
python pipeline.py --fetch-catalog
```

Chọn đúng một nguồn catalog. `--catalog` đọc snapshot `/dxdata` có
`schemaVersion: 1`, `songs[].{title,artist,sheets}` và
`sheets[].{id,type,difficulty}`. `--fetch-catalog` mới gửi GET đến
`https://miruku.dxrating.net/api/v1/dxdata`; không theo redirect và không lấy
tài nguyên mà metadata trỏ đến. Không cần mạng nếu dùng snapshot cục bộ.

### `maidata.txt`

Chỉ nhập EXPERT, MASTER và Re:MASTER, tương ứng Simai nhiều dòng trong
`&inote_4`, `&inote_5` và `&inote_6`. Bỏ qua `&inote_2` (BASIC) và `&inote_3`
(ADVANCED); tệp chỉ có các mức này không báo lỗi. Đọc `&title`, `&artist` và
`&first` (độ lệch tính bằng giây, có dấu). `&first`
được đổi sang mili giây, làm tròn đến số nguyên gần nhất; ở đúng điểm giữa thì
làm tròn ra xa 0. BPM lấy từ chỉ thị `(BPM)` đầu chart, không dùng BPM lúc đổi
nhịp hay BPM trong catalog.

Có thể thêm `&type=dx` hoặc `&type=std` cho cả tệp, ghi đè bằng `&type_N` cho
từng `&inote_N`, hoặc chỉ rõ `&sheetId_N` cho chart đó. Không suy ra DX/Standard
từ tên thư mục, độ khó hay số lượng ứng viên trong catalog. Xem
`demo/input/alpha/maidata.txt` để biết định dạng.

### JSON

Mỗi tệp chứa một object hoặc mảng các object. Ví dụ chỉ chứa lưới nhịp trống:

```json
{"sheetId":"dsht_2222222222","simai":"(120){4},,,E","initialBpm":120,"offsetMs":-126}
```

- Bỏ qua BASIC hoặc ADVANCED trước khi kiểm tra mapping và nội dung, dù độ khó
  được ghi trực tiếp (`basic`/`bas`, `advanced`/`adv`) hay xác định từ `sheetId`
  trong catalog.
- Với chart được nhập, dùng `sheetId` hợp lệ có trong catalog; mọi metadata đi
  kèm phải khớp với ID.
  Nếu không có ID, bắt buộc đủ `title`, `artist`, `type`, `difficulty` ở cùng cấp
  và chỉ có đúng một kết quả sau khi chuẩn hoá Unicode NFKC, casefold và cắt
  khoảng trắng hai đầu. `type` nhận `dx`/`deluxe` hoặc `std`/`standard`;
  `difficulty` nhận `expert`, `master`, `remaster` hoặc `exp`, `mas`,
  `re:master`, `re:mas`.
- `initialBpm` là số hữu hạn lớn hơn 0, phải trùng BPM mở đầu trong `simai`.
  `offsetMs` là số nguyên có dấu trong khoảng `±9007199254740991`.
- Kiểm tra cấu trúc cơ bản: BPM mở đầu, chia nhịp `{N}` dương, các cặp ngoặc
  cân bằng và dấu phẩy trước `E` kết thúc. Không phân tích từng nốt, kiểm tra
  nhịp về mặt âm nhạc hay bảo đảm chart chơi được.

## State và bản xuất

SQLite dùng trực tiếp migration `../preview-service/migrations/0001_chart_previews.sql`.
Checksum SHA-256 tính trên JSON ASCII gọn, khoá sắp xếp của `initialBpm` (số
thực), `offsetMs` và `simai`. Simai được chuẩn hoá xuống dòng LF, bỏ chú thích
`||` và khoảng trắng cuối dòng/ngoài khối; không cố quy các cách viết Simai tương
đương về một dạng. Bản ghi cùng sheet ID và checksum được gộp; nếu nội dung khác
nhau hoặc có bản lỗi cùng ID đã xác định, không cập nhật sheet đó. Bản cũ và các
sheet thiếu đầu vào vẫn được giữ. Không có thao tác xoá tự động. Chỉ xuất các
sheet đang hoạt động mà catalog hiện tại xác nhận là EXPERT, MASTER hoặc
Re:MASTER, kể cả khi thiếu đầu vào ở lần chạy này. Simai cũ ở độ khó thấp hoặc
có ID không còn trong catalog vẫn nằm nguyên trong SQLite, nhưng không xuất.
Khi bộ lọc làm thay đổi sheet nào được nhìn thấy, revision của manifest tăng
ngay cả khi nội dung và version từng chart không đổi.

Thư mục xuất dành riêng cho đúng 5 tệp:

| Tệp | Nội dung |
| --- | --- |
| `previews.json` | `schemaVersion`, `revision`, `updatedAt`, `totalCharts` và `charts` theo sheet ID; mỗi chart có cùng trường với API preview. `updatedAt` là thời điểm lưu bản ghi có version cao nhất, hoặc `null` nếu chưa có chart. |
| `previews.json.gz` | Cùng byte JSON sau khi giải nén; gzip không ghi timestamp của lần chạy. |
| `manifest.json` | `revision` và bảng `charts` ánh xạ sheet ID sang version theo API manifest. |
| `unmatched.json` | Danh sách vị trí và mã lỗi; không chép lại nội dung chart. |
| `report.json` | Revision, số lượng theo trạng thái và kích thước byte của cả 5 tệp. `files` đếm tệp đã quét; các dòng BASIC/ADVANCED bị bỏ qua không tính vào `records` hay lỗi mapping. `blockedRecords` đếm bản hợp lệ bị chặn bởi đầu vào trùng; `retainedSheets` đếm sheet có trong bản xuất nhưng không được chấp nhận từ đầu vào lần này. |

JSON được sắp xếp khoá. CLI ghi và đồng bộ các tệp tạm trước khi thay từng tệp,
thay `manifest.json` cuối cùng. Việc thay thế là nguyên tử theo từng tệp, không
phải theo cả bộ. Chạy tuần tự khi dùng chung state/output. Nếu xuất bị gián
đoạn sau khi SQLite đã lưu, chạy lại để xuất lại cùng version; nếu tiến trình bị
buộc dừng, có thể cần dọn tệp tạm `.preview-*` còn sót trước khi chạy lại. Không
xoá SQLite trừ khi muốn khởi tạo lại lịch sử version.

Lỗi từng đầu vào được ghi vào `unmatched.json`; CLI vẫn trả mã 0 nếu xuất được.
Lỗi toàn cục (catalog, SQLite, thư mục hay ghi tệp) trả mã 1. Các thư mục mặc
định `input/`, `state/`, `output/` được Git bỏ qua; nếu dùng đường dẫn khác, hãy
chọn vị trí ngoài repo hoặc tự thêm quy tắc bỏ qua.