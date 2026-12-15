# SPEC — Hệ thống dịch truyện (manga / manhwa / manhua)

Trạng thái: bản nháp v1 · Ngôn ngữ lưu trữ: JA/KO/ZH → VI
Phạm vi tài liệu: thiết kế hệ thống + thứ tự triển khai + tiêu chí nghiệm thu từng phần.

---

## 1. Mục tiêu

- Extension browser đọc truyện: chụp vùng trang → dịch → hiển thị overlay đè lên text gốc.
- DB dùng chung nhiều user: bản dịch tích lũy, không dịch lại nội dung đã có.
- AI post-edit + glossary để nâng chất lượng dịch, thống nhất thuật ngữ.
- Dataset store phục vụ huấn luyện/đối chiếu về sau.

Ngoài phạm vi: phát hành lại nội dung có bản quyền, decode DRM.

## 2. Kiến trúc

```
[Extension MV3] ──REST──▶ [Server API] ──▶ [OCR/Translate engine]
      ▲                        │            (Lens / Google / LLM)
      │                        ▼
      └── overlay ◀── [TM DB (SQLite WAL)] ──▶ [Dataset store (bucket)]
```

Thành phần:

| # | Thành phần | Trách nhiệm |
|---|---|---|
| A | Extension (content script + service worker + offscreen) | Capture vùng chọn, gọi API, render overlay |
| B | Server API (FastAPI) | Điều phối, auth nhẹ, sync |
| C | Engine dịch | Google Translate (draft) → LLM post-edit (refined) |
| D | TM DB | Segments, terms, settings — nguồn truth duy nhất |
| E | Dataset store | Log bản dịch + export COCO/JSONL |

## 3. Data model

```sql
CREATE TABLE series (
  id TEXT PRIMARY KEY,            -- uuid
  title TEXT NOT NULL,
  site TEXT,                      -- nguồn (để đối chiếu sau)
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE segments (
  id TEXT PRIMARY KEY,
  series_id TEXT NOT NULL REFERENCES series(id),
  chapter INTEGER NOT NULL,
  page INTEGER,                   -- vị trí tương đối, NULL nếu không xác định
  bbox_json TEXT NOT NULL,        -- {"x":..,"y":..,"w":..,"h":..} theo tỉ lệ ảnh gốc
  source_norm TEXT NOT NULL,      -- text đã chuẩn hóa (NFKC, trim, lower)
  source_raw TEXT NOT NULL,
  translation TEXT NOT NULL,
  lang_pair TEXT NOT NULL,        -- 'ja-vi', 'ko-vi', ...
  engine TEXT NOT NULL,           -- 'lens' | 'google' | 'llm' | 'manual'
  status TEXT NOT NULL DEFAULT 'draft',  -- draft | refined | confirmed
  version INTEGER NOT NULL DEFAULT 1,    -- optimistic locking
  created_by TEXT,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX idx_seg_series ON segments(series_id, chapter, page);
CREATE INDEX idx_seg_norm ON segments(source_norm);

CREATE TABLE terms (
  id TEXT PRIMARY KEY,
  series_id TEXT REFERENCES series(id),  -- NULL = áp dụng toàn cục
  source_term TEXT NOT NULL,
  target_term TEXT NOT NULL,
  pos TEXT,                       -- character | item | skill | location | ...
  notes TEXT,
  UNIQUE(series_id, source_term)
);

CREATE TABLE term_aliases (
  term_id TEXT NOT NULL REFERENCES terms(id),
  alias TEXT NOT NULL,
  lang TEXT
);

CREATE TABLE settings (
  user_id TEXT,                   -- NULL = default toàn cục
  series_id TEXT,                 -- NULL = áp dụng mọi series
  key TEXT NOT NULL,              -- tone | sfx_style | name_romanization | ...
  value TEXT NOT NULL,
  UNIQUE(user_id, series_id, key)
);
```

Quy ước: user-specific setting ghi đè global; global ghi đè mặc định hệ thống.

## 4. API contract

| Method | Đường dẫn | Chức năng |
|---|---|---|
| POST | `/v1/translate` | Nhận ảnh crop + ngữ cảnh, trả JSON segments (dịch + cache) |
| GET | `/v1/segments?series_id&chapter` | Lấy toàn bộ segment đã dịch của chap |
| POST | `/v1/segments/{id}` | Cập nhật bản dịch (user sửa) + version check |
| GET | `/v1/terms?series_id` | Danh sách thuật ngữ |
| POST | `/v1/settings` | Ghi thiết lập (per-user / per-series) |
| GET | `/v1/ping` | Health check |

Luồng dịch:

```
capture bbox → POST /v1/translate
  → engine=Lens OCR + Google Translate (draft, lưu DB)
  → trả kết quả ngay cho extension
  → LLM post-edit chạy nền → status=refined → đẩy update qua SSE
```

## 5. Thứ tự thực hiện & tiêu chí đạt

### Giai đoạn 1 — Capture + OCR + overlay (MVP)

Nội dung: content script chụp vùng chọn (canvas), gửi server, server gọi Lens OCR + dịch, render overlay.

- [ ] Tiêu chí: với 1 trang truyện mẫu, overlay hiển thị đúng vị trí ≥ 90% bubble nhận diện được.
- [ ] Tiêu chí: thời gian từ chụp đến hiển thị ≤ 5s (mạng LAN/cùng máy).
- [ ] Tiêu chí: hoạt động lại với trang dùng canvas-render (không phụ thuộc cấu trúc DOM).
- Không thuộc phạm vi: multi-user, cache, glossary.

### Giai đoạn 2 — TM DB (cache + tái sử dụng)

Nội dung: lưu segment vào SQLite, lookup trước khi dịch.

- [ ] Tiêu chí: lần dịch lại cùng trang trả kết quả ≤ 200ms, không gọi OCR lại (kiểm chứng qua log).
- [ ] Tiêu chí: tắt mạng, mở lại trang đã dịch → vẫn hiển thị đầy đủ từ cache DB.
- [ ] Tiêu chí: bubble trùng nội dung (trang khác, text giống nhau) nhận bản dịch đã lưu.

### Giai đoạn 3 — Glossary + settings + AI post-edit

Nội dung: bảng terms/settings, LLM post-edit, inject glossary vào prompt.

- [ ] Tiêu chí: bubble chứa thuật ngữ đã định nghĩa → bản dịch dùng đúng thuật ngữ (100% trên bộ test ≥ 20 câu).
- [ ] Tiêu chí: status pipeline hoạt động: draft → refined → confirmed, sửa tay không bị AI ghi đè.
- [ ] Tiêu chí: đổi setting (tone/sfx_style) → bản dịch mới render lại theo setting không cần chụp lại.

### Giai đoạn 4 — Multi-user + sync

Nội dung: users table, SSE sync, conflict resolution theo version.

- [ ] Tiêu chí: 2 client cùng lúc, sửa segment ở 1 phía → phía kia cập nhật sau sync ≤ 5s.
- [ ] Tiêu chí: 2 client sửa cùng segment cùng lúc → không mất dữ liệu, bản sau có version cao hơn, bản cũ lưu lịch sử.

### Giai đoạn 5 — Dataset + thống kê

Nội dung: export COCO/JSONL, log thống kê match rate/coverage.

- [ ] Tiêu chí: script export sinh JSONL + COCO hợp lệ từ DB hiện có.
- [ ] Tiêu chí: dashboard/log thống kê: số segment, match rate, glossary hit rate.

## 6. Rủi ro & dự phòng

| Rủi ro | Ảnh hưởng | Dự phòng |
|---|---|---|
| Lens endpoint thay đổi | OCR gãy | Adapter layer tách engine, thay được engine khác |
| Google Translate rate limit | Draft chậm | Cache + batch + throttle |
| Conflict nhiều user | Mất dữ liệu | Optimistic locking + history |
| DB lớn dần | Chậm | Index theo (series_id, chapter), chỉ giữ bbox+tmd không lưu ảnh gốc trong DB |

## 7. Nghiệm thu cuối hệ thống

- [ ] Mở trang truyện bất kỳ trong danh sách hỗ trợ → overlay hiển thị, có thể tắt/bật.
- [ ] Tắt mạng, mở lại trang đã dịch → nội dung vẫn có (cache DB).
- [ ] Toàn bộ test suite pass (unit + integration).
- [ ] README + tài liệu spec cập nhật khớp với code.
