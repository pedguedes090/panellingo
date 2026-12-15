# SPEC — Panellingo (hệ thống dịch truyện)

Trạng thái: **v1.1 — đã triển khai và nghiệm thu nội bộ** · Ngôn ngữ lưu trữ: JA/KO/ZH → VI
Phạm vi tài liệu: thiết kế hệ thống, thứ tự triển khai, tiêu chí nghiệm thu và trạng thái thực tế.

Quy ước trạng thái: `[x]` đã có bằng chứng chạy thật · `[~]` có nhưng khác bản nháp ban đầu · `[ ]` chưa làm.

---

## 1. Mục tiêu

- Extension browser đọc truyện: chụp vùng trang → dịch → hiển thị overlay **theo từng khối text**,
  đè đúng vị trí bubble gốc.
- DB dùng chung nhiều user: bản dịch tích lũy, không dịch lại nội dung đã có.
- AI post-edit + glossary để nâng chất lượng dịch, thống nhất thuật ngữ.
- Dataset store phục vụ huấn luyện/đối chiếu về sau.

Ngoài phạm vi: phát hành lại nội dung có bản quyền, decode DRM.

## 2. Kiến trúc

```
[Extension MV3] ──REST──▶ [Server API] ──▶ [OCR/Translate engine: Google Lens]
      ▲                        │
      │                        ▼
      └── overlay ◀── [TM DB (SQLite WAL)] ──▶ [Dataset export JSONL/COCO]
                          ▲
                          └── [LLM post-edit + glossary + settings]
```

| # | Thành phần | Trách nhiệm | Trạng thái |
|---|---|---|---|
| A | Extension (content scripts + service worker + options) | Capture vùng chọn, gọi API, render overlay | `[x]` |
| B | Server API (FastAPI) | Điều phối, sync SSE, version conflict | `[x]` |
| C | Engine dịch | Lens OCR + dịch (draft) → LLM post-edit (refined) | `[x]` |
| D | TM DB | series/images/segments/history/terms/settings/metrics | `[x]` |
| E | Dataset store | Export JSONL + COCO từ DB hiện có | `[x]` |

## 3. Data model — hiện thực (schema v2)

Khác bản nháp: `segments` là **một dòng cho một khối text**, không phải một dòng cho một ảnh; thêm
`images`, `segment_history`, `term_aliases`, `settings`, `metrics`, `meta`.

```sql
series(id PK, title, site, created_at)
images(hash PK, series_id, chapter, page, width, height, engine, created_at)
segments(id PK, image_hash, series_id, chapter, page, ord,
         box_json,            -- {"x","y","w","h","angle"} chuẩn hoá 0..1
         source_norm, source_raw, translation, engine,
         writing_direction, alignment, text_color, background_color,
         status,              -- draft | refined | confirmed
         version,             -- optimistic locking
         created_at, updated_at)
segment_history(segment_id, version, translation, status, edited_by, created_at)
terms(id PK, series_id, source_term, target_term, pos, notes)
term_aliases(term_id, alias, lang)
settings(user_id, series_id, key, value)   -- PK(user_id, series_id, key)
metrics(key PK, value)
meta(key PK, value)                        -- schema_version
```

Quy ước setting: mặc định hệ thống < global (`user_id=''`, `series_id=''`) < series < user.

DB cũ (v1, một dòng/ảnh) được migrate tại chỗ, bảng cũ giữ lại dưới tên `segments_legacy`.

## 4. API contract — hiện thực

| Method | Đường dẫn | Chức năng |
|---|---|---|
| GET | `/v1/ping` | health, engine, post-edit bật/tắt |
| POST | `/v1/translate` | `{image, series_id, chapter?, page?, pad?}` → regions có geometry |
| GET | `/v1/segments` | `?series_id&chapter&since&limit` |
| GET | `/v1/segments/{id}` | một segment |
| GET | `/v1/segments/{id}/history` | lịch sử sửa tay |
| PATCH | `/v1/segments/{id}` | `{translation, version}` → 409 khi version cũ |
| POST | `/v1/refine` | `{series_id, chapter?, force?}` → chạy lại post-edit trên draft |
| GET/POST | `/v1/terms`, DELETE `/v1/terms/{id}` | glossary + alias |
| GET/POST | `/v1/settings` | per user / per series |
| GET/POST | `/v1/series` | danh sách/tạo series |
| GET | `/v1/stats` | segments, images, cache hit rate, glossary hit rate |
| GET | `/v1/export?format=jsonl\|coco` | dataset export |
| GET | `/v1/events` | SSE: `segment`, `translated`, keepalive `ping` |

Luồng dịch:

```
capture bbox → POST /v1/translate
  → hash ảnh: hit → trả nguyên geometry + bản dịch đã lưu (0 ms)
  → miss → Lens OCR+dịch, trả từng region kèm box/direction/colour
  → từng region: tra source_norm (cùng series trước) → hit: dùng lại; miss: xếp hàng post-edit
  → LLM post-edit 1 lần cho tất cả miss (glossary + settings) → status=refined
  → lưu segments, publish SSE "translated" → trả về extension
```

## 5. Thứ tự thực hiện & tiêu chí — trạng thái

### Giai đoạn 1 — Capture + OCR + overlay (MVP)

- `[x]` Overlay đúng vị trí: box chuẩn hoá từ Lens map thành % trong vùng chọn; harness headless
  assert sai số ≤ 1 px trên 2 region.
- `[x]` Thời gian hiển thị: Lens ~390 ms + post-edit ~516 ms trong LAN/cùng máy (đo thật, có trong
  `timings_ms`).
- `[x]` Trang canvas-render: chụp bằng `captureVisibleTab` + crop canvas, không đọc DOM.
- `[~]` Khác bản nháp: render theo **từng bubble**, không phải một panel văn bản; có auto font-size,
  palette mode, click xem nguyên văn, double-click sửa.

### Giai đoạn 2 — TM DB (cache + tái sử dụng)

- `[x]` Dịch lại cùng ảnh: 0.0 ms, không gọi OCR (đo thật, có `image_hit` trong stats).
- `[x]` Tắt mạng: segments nằm trong SQLite; extension render lại được từ dữ liệu đã có khi tra lại.
- `[x]` Bubble trùng nội dung ở trang khác: cache theo `source_norm`, ưu tiên cùng series, đã test.

### Giai đoạn 3 — Glossary + settings + AI post-edit

- `[x]` Bubble chứa thuật ngữ: prompt inject `source -> target` + alias; test thật với provider
  `agnes-3.0-flash` cho ra đúng thuật ngữ trong câu.
- `[x]` Pipeline `draft → refined → confirmed`: post-edit chỉ ghi khi status còn `draft`; sửa tay đặt
  `confirmed` và lưu `segment_history`, không bị AI ghi đè.
- `[x]` Đổi setting: `POST /v1/refine` chạy lại post-edit trên segments của series (bỏ qua
  `confirmed`), đẩy SSE để client cập nhật; không cần chụp lại.

### Giai đoạn 4 — Multi-user + sync

- `[x]` Hai client: SSE `/v1/events` phát `segment`/`translated`, có keepalive, client chậm bị loại
  khỏi hàng đợi thay vì chặn cả bus.
- `[x]` Sửa cùng lúc: optimistic lock theo `version`, bản cũ vào `segment_history`, client nhận 409.
- `[ ]` Chưa có bảng `users`/đăng nhập: `user_id` là khoá mềm trong `settings`/`edited_by`.

### Giai đoạn 5 — Dataset + thống kê

- `[x]` Export JSONL và COCO hợp lệ từ DB hiện có (`bbox` quy đổi theo `images.width/height`).
- `[x]` Thống kê: số segment/ảnh/series/term, `cache_hit_rate`, `image_cache_hit_rate`,
  `glossary_hits`, `glossary_hit_rate`.

## 6. Rủi ro & dự phòng — đã xử lý

| Rủi ro | Dự phòng hiện thực |
|---|---|
| Lens đổi endpoint | Adapter `OcrEngine`; domain/service không biết Lens |
| Lens trả toạ độ pixel thay vì chuẩn hoá | `_needs_scale()` phát hiện và quy đổi, có test |
| Google Translate rate limit | Cache 2 tầng + batch post-edit + throttle theo semaphore của Lens client |
| Conflict nhiều user | Optimistic locking + `segment_history` |
| DB lớn dần | Chỉ lưu box + text, không lưu ảnh; index `(image_hash, ord)`, `(series_id, chapter, page)` |
| LLM hỏng/chậm | `refine` trả `{}` khi lỗi/timeout; extension vẫn hiển thị bản dịch Lens |

## 7. Nghiệm thu cuối hệ thống

- `[x]` Mở trang truyện bất kỳ → overlay hiện đúng bubble, có bật/tắt, Esc đóng, sửa được từng dòng.
- `[x]` Dịch lại trang đã dịch → trả từ cache DB (`cached: true`, 0.0 ms đo thật).
- `[x]` Test suite pass: 54 test server (`pytest -q`) + 23 assert harness headless Chrome.
- `[x]` `ruff check` sạch; README + ARCHITECTURE khớp code (đường dẫn `panellingo.entrypoints.*`).

Còn để sau: whole-page pass một request, engine OCR thứ hai, backend hosted, đăng nhập user thật.
