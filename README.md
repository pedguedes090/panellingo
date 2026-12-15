# chromelen

Tiện ích dịch truyện tranh (manga / manhwa / manhua) — capture vùng chọn, OCR + dịch qua Google Lens, hiển thị overlay.

## Cấu trúc

```
chromelen/
├── SPEC.md                  # đặc tả hệ thống + lộ trình
├── server/                  # FastAPI + engine OCR
│   ├── app/
│   │   ├── main.py          # API endpoints
│   │   └── engines/lens.py  # wrapper Google Lens
│   ├── tests/
│   ├── pyproject.toml
│   └── .venv/
└── extension/               # Chrome extension (MV3)
    ├── manifest.json
    ├── background.js        # service worker: capture + gọi API
    ├── content.js           # chọn vùng + render overlay
    └── content.css
```

## Chạy server

```bash
cd server
.venv/Scripts/python.exe -m uvicorn app.entrypoints.api:app --port 8000
```

Server chạy tại `http://127.0.0.1:8000`:
- `GET /v1/ping` — health check
- `POST /v1/translate` — body `{"image": "<base64 PNG>", "series_id": "..."}` → `{"source", "translation", "engine", "cached"}`
- `GET /v1/segments?series_id=&since=` — đồng bộ bản dịch giữa các client
- `PATCH /v1/segments/{id}` — sửa bản dịch (kèm version, conflict → 409)
- `GET/POST /v1/terms` — bảng thuật ngữ (glossary)
- `GET /v1/stats` — thống kê
- `GET /v1/export` — xuất dataset JSONL

## Cấu hình (env)

| Biến | Mặc định | Chức năng |
|---|---|---|
| `DB_PATH` | `chromelen.db` | Đường dẫn SQLite |
| `LLM_API_KEY` | *(trống)* | Key AI post-edit — không có thì dùng bản dịch Lens thẳng |
| `LLM_BASE_URL` | `https://api.openai.com/v1` | Endpoint API tương thích OpenAI |
| `LLM_MODEL` | `gpt-4o-mini` | Model post-edit |

Cache hoạt động ngay không cần key: lần 2 dịch cùng ảnh trả về trong vài ms.

## Load extension

1. Mở `chrome://extensions`
2. Bật **Developer mode**
3. **Load unpacked** → chọn thư mục `extension/`

## Dùng

1. Bấm icon extension trên trang cần dịch
2. Kéo chuột chọn vùng chứa text
3. Bản dịch hiện trong panel — Esc để đóng

## Yêu cầu

- Python 3.10+
- Chrome/Edge
- Kết nối mạng (Lens API gọi ra ngoài)

## API của Lens

Endpoint `lens.google.com/v3/upload` — miễn phí, không cần key, quota giới hạn theo IP.
