# Mobile — Android app & iOS utility

Mục tiêu: cùng một sản phẩm Panellingo, ba bề mặt. Extension vẫn là nơi đọc trên desktop; mobile là
nơi người ta thực sự đọc truyện. Điểm chung duy nhất phải giữ nguyên là **contract vùng text**
(`source`, `translation`, `box{x,y,w,h}`, `writing_direction`, `alignment`, `status`, `version`) —
đúng cái server đang trả về. Có nó thì TM, glossary, export và dataset dùng chung được.

## Kết luận nghiên cứu: mobile chạy được **hoàn toàn on-device**

| | OCR | Dịch | Kết quả |
|---|---|---|---|
| iOS 18+ | Vision `RecognizeTextRequest` (Swift concurrency API mới), trả observation có `boundingBox` chuẩn hoá | `Translation` framework — `TranslationSession`, model on-device dùng chung với app Translate | Không cần server, không cần mạng sau khi tải model |
| Android | ML Kit Text Recognition v2: model riêng cho **Japanese / Chinese / Korean / Latin** (unbundled ~260 KB + model tải động) | ML Kit Translation: 50+ ngôn ngữ gồm **vi / ja / zh**, model tải động theo cặp | Không cần server, chạy offline sau lần tải model đầu |

Hệ quả kiến trúc: mobile **không gọi Lens**. Lens là engine của server, tốn quota theo IP và cần
mạng. Trên máy người dùng đã có OCR + dịch offline, nhanh hơn và riêng tư hơn. Server trở thành
*tuỳ chọn*: dùng khi muốn đồng bộ TM/glossary giữa các thiết bị, hoặc khi cần chất lượng post-edit
của LLM.

## Kiến trúc chung (giống hệt nhau ở hai nền tảng)

```
share/capture ảnh  →  OCR (region + box)  →  TM lookup (SQLite)  →  dịch phần thiếu  →  render overlay
                                                        │
                                              tuỳ chọn: POST /v1/segments  (sync)
```

- TM local là nguồn sự thật trên thiết bị; sync là best-effort, xung đột xử lý bằng `version` như
  server (409 → giữ bản local, đánh dấu cần review).
- Glossary đọc từ server nếu có, nếu không thì một file JSON import tay.
- Export JSONL/COCO cùng schema `pairs.jsonl` / `coco.json` của `panellingo dataset` để gộp dataset.

## iOS — "Panellingo Share" (iOS 18+)

Bề mặt chính là **Share Extension**, không phải một app phải mở:

1. Trong app đọc truyện/Ảnh/Safari → Share → Panellingo.
2. Extension nhận `UTType.image`, chạy `RecognizeTextRequest` (`.accurate`, `usesLanguageCorrection`).
3. Chuẩn hoá `boundingBox` (Vision gốc ở góc dưới-trái, phải lật trục Y) thành box 0..1 giống server.
4. Tra TM local (SwiftData) → dịch phần thiếu bằng `TranslationSession`, gộp một batch.
5. Render `SwiftUI` đè lên ảnh: box bo góc, chữ tự co, chạm để xem nguyên văn, sửa tay → lưu
   `status = confirmed`.
6. Nút "Lưu vào bộ nhớ" (ghi TM) và "Xuất" (ảnh đã dịch hoặc JSONL).

Ràng buộc phải chấp nhận: extension bị giới hạn bộ nhớ (~120 MB) nên ảnh lớn phải downscale trước
khi OCR; `TranslationSession` cần model đã tải, lần đầu sẽ hỏi người dùng.

## Android — app + share target + overlay

Hai đường vào, một pipeline:

- **Share target** (`ACTION_SEND` image): mở activity xem kết quả, giống iOS.
- **Overlay trên app khác** (tuỳ chọn, cần `SYSTEM_ALERT_WINDOW`): đọc màn hình đang xem rồi vẽ box
  đè lên. Đây là điểm ăn tiền so với extension, nhưng cũng là phần dễ vỡ nhất — làm sau cùng.

Pipeline: `InputImage` → `TextRecognition` (script model theo ngôn ngữ nguồn) → region + box → Room
(SQLite) TM → `Translator` (ML Kit, model tải động) → Compose overlay. Xuất JSONL/COCO như trên.

## Thứ tự làm (mỗi bước có tiêu chí nghiệm thu)

| # | Bước | Xong khi |
|---|---|---|
| M0 | `docs/MOBILE.md` + `mobile/contract/regions.schema.json` | schema mô tả đúng `regions[]` server trả về, có ví dụ thật |
| M1 | Android: skeleton Gradle, Room TM, ML Kit OCR pipeline | unit test trên JVM: parse kết quả OCR giả → region đúng box; `assembleDebug` chạy được |
| M2 | Android: dịch + cache + trạng thái draft/refined/confirmed | test JVM với `Translator` bọc interface, không gọi model thật |
| M3 | Android: share target + màn hình overlay Compose | build APK, cài qua `adb`, ảnh mẫu cho ra box đúng vị trí |
| M4 | Android: sync tuỳ chọn với server (`/v1/segments`, `/v1/terms`, version conflict) | test JVM với HTTP server nội bộ |
| M5 | Android: export JSONL/COCO + mở bằng `panellingo dataset` | file xuất ra đọc được bằng loader của server |
| M6 | iOS: app + Share Extension, Vision + Translation, SwiftData TM | mã nguồn hoàn chỉnh + test Swift Package cho phần thuần logic |
| M7 | iOS: overlay SwiftUI + sửa tay + export | như trên |
| M8 | Đóng gói: hướng dẫn build, screenshot, README mobile | người khác làm theo build được |

Trạng thái thực tế của môi trường này: **Android build được** (SDK ở
`%LOCALAPPDATA%\Android\Sdk`, JDK 17/21/25 có). **iOS không build được** — không có Xcode/macOS, nên
M6–M7 là *authoring + test phần logic thuần*, phải nói rõ chứ không được claim là đã chạy.

## Việc sâu đã đóng cho phần desktop/server

Sáu khoảng trống dưới đây là danh sách "phát triển sâu từng chức năng", xếp theo mức thiệt hại khi
thiếu. Tất cả đã xong, mỗi dòng kèm bằng chứng chạy được:

| # | Việc | Trạng thái | Bằng chứng |
|---|---|---|---|
| 1 | Test builder dataset (dedupe/filter/split, upload PUT) | `[x]` | `server/tests/unit/test_dataset.py`, 6 test, HTTP server nội bộ thật |
| 2 | `/v1/refine` gọi được từ UI | `[x]` | nút `ai` trên toolbar + nút "Refine series" ở options; `POST /v1/refine` |
| 3 | OCR engine thứ hai sau `OcrEngine` | `[x]` | `infrastructure/ocr/vision.py` (`VisionOcr`), chọn bằng `PANELLINGO_OCR_ENGINE`, 9 test với stub server |
| 4 | Overlay tôn trọng `angle` | `[x]` | `render.js` phát `transform: rotate()`, harness có kiểm tra 8° |
| 5 | Test tải 50+ box/trang | `[x]` | harness vẽ 60 region; `run-chrome-load.sh` đo 11.3 ms/lượt (ngân sách 50 ms) |
| 6 | SSE client trong extension | `[x]` | worker giữ `/v1/events`, `/v1/ping` trả `subscribers`, `applyRemote` cập nhật box; 9 test parser + 6 kiểm tra harness |

Còn lại của hướng mobile nằm ở bảng M0–M8 phía trên.
