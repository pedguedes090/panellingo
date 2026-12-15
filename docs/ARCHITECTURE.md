# Architecture

## Components

```
server/src/panellingo/
├── entrypoints/
│   ├── api.py               create_app(): CORS, router, DomainError -> HTTP mapping, lifespan
│   └── cli.py               serve | translate | stats | export
├── core/
│   ├── config.py            Settings (pydantic-settings, PANELLINGO_ prefix, .env aware)
│   ├── exceptions.py        DomainError, EngineError, NotFoundError, ConflictError
│   └── events.py            EventBus feeding /v1/events (SSE), slow clients dropped
├── infrastructure/
│   ├── ocr/lens.py          LensOCR: image bytes -> EngineOutput(regions with geometry)
│   └── llm.py               PostEditor: one batched chat call, glossary + style aware
└── modules/translation/
    ├── domain/
    │   ├── entities.py      Box, EngineRegion, EngineOutput, TextRegion, TranslationResult
    │   └── protocols.py     OcrEngine, PostEditor (structural typing)
    ├── service/
    │   └── translation_service.py  use case: cache, refine, persist, publish events
    ├── repository/
    │   └── store.py         TranslationStore: schema v2, WAL, migrations, export
    ├── api/
    │   ├── routes.py        HTTP handlers: validate + delegate only
    │   └── schemas.py       request/response models
    └── facade.py            composition root + dependency providers + reset()
```

Dependencies point one way:

```
entrypoints → api → service → domain
                     ↓
             infrastructure (OCR, LLM)
             repository (SQLite)
```

`domain/` imports nothing from FastAPI, SQLite or HTTP. `service/` only sees domain entities,
protocols and the store. `api/` validates and delegates. `facade.py` is the only place that wires
concrete adapters, which is why tests can override two providers and nothing else.

## Data model (SQLite, schema v2)

```
series(id, title, site)
  └─ images(hash PK, series_id, chapter, page, width, height, engine)
       └─ segments(id, image_hash, series_id, chapter, page, ord, box_json,
                   source_norm, source_raw, translation, engine,
                   writing_direction, alignment, text_color, background_color,
                   status, version, updated_at)
            └─ segment_history(segment_id, version, translation, status, edited_by)

terms(id, series_id, source_term, target_term, pos, notes)
  └─ term_aliases(term_id, alias, lang)
settings(user_id, series_id, key, value)
metrics(key, value)
meta(key, value)            -- schema_version
```

One row per text region, not per screenshot: that is what makes geometry reusable on a cache hit and
lets a single line move between pages, chapters and series. `box_json` holds the normalised box, so
nothing depends on the pixel size of the crop.

Migrations run in `_migrate()`: a v1 table (no `box_json`) is renamed to `segments_legacy` and the new
schema is created. No user data is dropped silently.

## Request flow

```
POST /v1/translate
  ├─ sha256(image) → images.hit?  → return stored segments (geometry included), cached=true
  ├─ engine.translate(bytes)      → EngineOutput(regions, image_size)
  ├─ per region: source_norm → segments lookup (same series first, confirmed first)
  │     hit  → reuse translation + status
  │     miss → keep engine translation, queue for post-edit
  ├─ PostEditor.refine(misses, glossary, effective settings) → one chat call, JSON in/out
  ├─ store.save_translation(...)  → images + segments, transaction
  └─ EventBus.publish("translated") → /v1/events subscribers
```

Metrics bumped along the way (`image_hit`, `region_hit`, `region_miss`, `refine_ok`,
`glossary_hit`) are what `/v1/stats` reports as hit rates.

## Extension (JS side)

```
extension/
├── manifest.json            MV3, activeTab + scripting + storage, optional host permissions
├── background.js            captureVisibleTab, the single HTTP client, settings, glossary proxy
├── content/
│   ├── api.js               message bridge to the worker (content never calls fetch)
│   ├── selection.js         marquee: page-coordinate rect, Esc/right-click cancel, self cleanup
│   ├── capture.js           crop the screenshot; scale from image width, not from DPR
│   ├── render.js            the overlay: one box per region, fit text, edit, toolbar
│   └── main.js              orchestration, error text, generation counter, Esc
├── options.html|js          server URL (+ permission request), series, render mode, glossary CRUD
└── tests/                   harness.html (assertions), preview.html (visual), run-harness.sh
```

Renderer rules worth knowing:

- Box geometry is stored as percentages of the selection group, and the group is positioned in page
  coordinates, so boxes stay glued to the text while the page scrolls.
- Font size starts from `min(height × 0.42, width × 0.18)` (capped 9–20 px), shrinks until the text
  fits, then grows up to 32 px when a short line would leave the bubble empty.
- Palette mode uses the colours Lens detected, but only when the contrast ratio is at least 4.5;
  otherwise the dark panel wins.
- Inline edit sends `PATCH /v1/segments/{id}` with the version it rendered. A 409 is surfaced as
  "edited elsewhere" instead of clobbering the other client.
- `main.js` keeps a generation counter: a response that arrives after Esc is discarded, so a cleared
  overlay can never resurrect itself.

## Adding another OCR engine

1. Implement the `OcrEngine` protocol in `infrastructure/ocr/`: return `EngineOutput` with normalised
   boxes.
2. Register it in `facade.get_translation_service()` (or a factory when the choice is per request).
3. Nothing in `domain/`, `service/` or `api/` changes.

## Tests

```
server/tests/
├── unit/          store, lens region building, service, llm parsing, event bus
├── e2e/           API through TestClient with stubbed engine
└── integration/   live provider, skipped without credentials
extension/tests/
├── harness.html          geometry, fit, edit, hide/show, accumulation, Esc (23 assertions)
├── preview.html          both render modes for screenshots
├── run-chrome-load.sh    loads the extension in real Chrome via CDP, worker opens the options
│                         page, asserts the glossary came back from the live server
└── out/                  generated DOM dumps and screenshots (git ignored)
```

`scripts/cdp_capture.mjs` exists because headless Chrome refuses to open a `chrome-extension://`
URL: `--dump-dom` returns nothing, a CDP tab gets an error page, and `chrome.runtime.openOptionsPage`
fails without a browser window. Loading the extension through `Extensions.loadUnpacked` gives the
real id, and only then can its worker create the page.

Run: `pytest tests -q` inside `server/`, and `bash extension/tests/run-harness.sh` at the repo root.
