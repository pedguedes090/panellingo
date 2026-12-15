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

## Thứ tự làm — trạng thái thật

| # | Bước | Xong khi | Trạng thái |
|---|---|---|---|
| M0 | `docs/MOBILE.md` + contract vùng text | schema đúng `regions[]` server trả về | `[x]` contract nằm trong `SPEC.md` và được `mobile/android/core/.../model/Region.kt` + `PanellingoKit/Models/Region.swift` mirror lại |
| M1 | Android: Gradle, Room TM, ML Kit OCR | test JVM + `assembleDebug` | `[x]` 73 test `:core` + 26 test `:app`; APK debug 110 MiB build được tại máy |
| M2 | Android: dịch + cache + draft/refined/confirmed | test JVM với `Translator` giả | `[x]` `TranslatePageUseCaseTest` (engine/translator/memory giả) |
| M3 | Android: share target + overlay Compose | cài qua `adb`, ảnh mẫu đúng box | `[~]` code + build xong, **chưa chạy trên máy thật/emulator** (máy này không có thiết bị) |
| M4 | Android: sync `/v1/segments`, `/v1/terms`, 409 | test JVM với HTTP server nội bộ | `[~]` shape request/response có test (`WireJsonTest`), 409 và SSE parse có test; chưa gọi server thật từ app |
| M5 | Android: export JSONL/COCO | loader của server đọc được file xuất | `[~]` serialiser có test khớp thứ tự field; chưa chạy vòng export → `panellingo dataset` trên file thật |
| M6 | iOS: app + Share Extension, Vision + Translation, SwiftData | mã nguồn + test Swift Package | `[~]` 53 file Swift + 127 XCTest method, **chưa compile** (không có Xcode/macOS) |
| M7 | iOS: overlay SwiftUI + sửa tay + export | như trên | `[~]` như trên |
| M8 | Đóng gói: build guide, README mobile | người khác làm theo build được | `[x]` `mobile/android/README.md`, `mobile/ios/README.md`, CI job android + workflow ios trên `macos-15` |

Ký hiệu: `[x]` có bằng chứng chạy thật tại máy này · `[~]` có code và test nhưng chưa chạy được
trong môi trường hiện tại (lý do ghi ngay trong ô).

Môi trường: **Android build được** (SDK `%LOCALAPPDATA%\Android\Sdk`, Gradle 8.11.1 + JDK 21 —
JDK 25 không chạy được Gradle này). **iOS không compile được** — không có Xcode/macOS, nên M6–M7
chỉ là *authoring*, và `.github/workflows/ios.yml` trên runner `macos-15` là cổng kiểm chứng thật.
