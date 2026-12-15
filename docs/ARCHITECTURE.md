# Kiến trúc chromelen

## Sơ đồ thành phần

```
server/src/app/
├── entrypoints/
│   └── api.py              FastAPI factory, CORS, router registration
├── core/
│   ├── config.py           Settings (pydantic-settings), env-based
│   └── exceptions.py       DomainError, EngineError
├── infrastructure/
│   └── ocr/lens.py         Google Lens adapter (I/O boundary)
└── modules/
    └── translation/
        ├── domain/         protocols.py (OcrEngine), entities.py (TranslationResult)
        ├── service/        translation_service.py (use case)
        ├── api/            routes.py, schemas.py (HTTP layer)
        └── (facade.py)     composition + public gateway
```

## Luồng phụ thuộc (1 chiều, không vòng)

```
entrypoints → api → service → domain
                      ↓
              infrastructure (engines/OCR)
```

- `domain/` thuần Python: không import fastapi, sqlalchemy, redis
- `service/` chỉ làm việc với domain entities + protocols
- `infrastructure/` triển khai adapter cho domain protocols
- `api/` chỉ validate + điều phối, không chứa business logic
- `facade.py` là điểm giao tiếp duy nhất giữa các module

## Extension (JS side)

```
extension/
├── manifest.json
├── background.js         capture + fetch API server
└── content/
    ├── main.js           orchestration entry
    ├── selection.js      vùng chọn
    ├── capture.js        crop ảnh
    ├── overlay.js        panel hiển thị
    └── api.js            bridge → background
```

Content script không gọi network trực tiếp — mọi fetch qua background.js.

## Thêm engine OCR mới

1. Tạo adapter trong `infrastructure/ocr/` triển khai protocol `OcrEngine`
2. Đăng ký trong `facade.py` (hoặc factory riêng nếu phức tạp)
3. Domain/service không đổi

## Thêm endpoint mới

1. Model trong `api/schemas.py`
2. Handler trong `api/routes.py`
3. Logic đặt vào `service/` — handler chỉ validate + điều phối

## Test

```
tests/
├── conftest.py           anyio backend fixture
├── unit/                 test service/domain (mock deps)
├── integration/          test với DB thật (khi có)
└── e2e/                  test API qua TestClient
```

Chạy: `python -m pytest tests -v` từ thư mục `server/`.
