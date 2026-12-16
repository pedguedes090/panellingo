# Panellingo

Drag a box over any comic panel and read it in your language. The browser paints each translated
line back over the bubble it came from, and every line lands in a translation memory so the same
line is never translated twice.

Chrome / Edge 116+ · Manifest V3 · server runs on your own machine.

```
[content script]  drag, crop, render the overlay
       │  message
[service worker]  captureVisibleTab + the only HTTP call
       │  POST /v1/translate
[FastAPI server]  cache → OCR/translate → LLM post-edit → SQLite translation memory
       │
[Google Lens]  OCR + translation, per text region with geometry
```

## What actually happens on one drag

1. The content script dims the page, you drag a marquee, and it crops that rect out of the
   screenshot (`chrome.tabs.captureVisibleTab`, device pixels → CSS pixels by measuring the image).
2. The crop goes to the server as base64. The server hashes it and checks the translation memory.
3. On a miss it calls Google Lens, which returns one block per text region: source text, translation,
   normalised box (`x, y, w, h`, `angle`), writing direction, alignment and the detected colours.
4. Each region is looked up again by normalised text (so a line seen in chapter 3 is free in chapter
   40), then the misses go through the LLM post-edit in one batched call with the series glossary and
   the style settings injected.
5. Everything is stored per region and returned. The extension positions one box per region over the
   selection with `left/top/width/height` percentages, sizes the text to fit, and lets you peek at the
   original (click), correct it (double-click, optimistic versioning), hide or close it.

## Quick start

Server (Python 3.10+):

```bash
cd server
python -m venv .venv
.venv/Scripts/python -m pip install -e ".[dev]"     # Windows; .venv/bin/python elsewhere
cp .env.example .env                                # optional: LLM post-edit credentials
.venv/Scripts/python -m panellingo.entrypoints.cli serve --port 8000
# or: .venv/Scripts/python -m uvicorn panellingo.entrypoints.api:app --port 8000
```

Extension:

1. `chrome://extensions` → enable **Developer mode** → **Load unpacked** → pick `extension/`.
2. Click the Panellingo icon, drag a box around a bubble.
3. Click the icon again to translate another bubble without losing what is on screen. Esc closes everything.

The options page (right-click the icon → Options) holds the server URL, default series, render mode,
a connection test and the glossary editor.

## API

| Method | Path | Purpose |
|---|---|---|
| GET | `/v1/ping` | health, engine name, whether post-edit is configured |
| POST | `/v1/translate` | `{image, series_id, chapter?, page?, pad?, refresh?}` → regions with geometry |
| GET | `/v1/segments` | `?series_id&chapter&since&limit` |
| GET | `/v1/segments/{id}` | one segment |
| GET | `/v1/segments/{id}/history` | previous versions of an edited line |
| PATCH | `/v1/segments/{id}` | `{translation, version}` — 409 on a stale version |
| POST | `/v1/refine` | `{series_id, chapter?, force?}` — re-run post-edit over stored drafts |
| GET/POST | `/v1/terms` · DELETE `/v1/terms/{id}` | glossary, with aliases |
| GET/POST | `/v1/settings` | per user / per series key-value settings |
| GET/POST | `/v1/series` | series registry with segment counts |
| GET | `/v1/stats` | counts, cache hit rate, glossary hit rate |
| GET | `/v1/export?format=jsonl\|coco` | dataset export |
| GET | `/v1/events` | server-sent events: `segment`, `translated` |

`POST /v1/translate` response, abbreviated:

```json
{
  "source": "おはよう",
  "translation": "Chào buổi sáng",
  "engine": "lens",
  "cached": false,
  "image_width": 400,
  "image_height": 120,
  "timings_ms": {"total": 906.0, "ocr": 390.0, "refine": 516.0},
  "regions": [
    {
      "id": 1,
      "source": "おはよう",
      "translation": "Chào buổi sáng",
      "box": {"x": 0.045, "y": 0.342, "w": 0.183, "h": 0.083, "angle": -0.004},
      "writing_direction": "horizontal",
      "alignment": "left",
      "text_color": "#2d2d2d",
      "background_color": "#ffffff",
      "status": "refined",
      "version": 1,
      "cached": false
    }
  ]
}
```

## Configuration

Environment variables, prefix `PANELLINGO_`, read from `server/.env`, `server/../.env` or the real
environment.

| Variable | Default | Meaning |
|---|---|---|
| `DB_PATH` | `panellingo.db` | SQLite file (WAL enabled) |
| `TARGET_LANGUAGE` | `vi` | output language |
| `OCR_LANGUAGE` | *(auto)* | force the source language |
| `REGION_PADDING` | `1.0` | grow each OCR box before storing it |
| `LLM_BASE_URL` | `https://api.openai.com/v1` | any OpenAI-compatible endpoint |
| `LLM_MODEL` | `gpt-4o-mini` | post-edit model |
| `LLM_API_KEY` | *(empty)* | empty ⇒ post-edit is skipped, Lens output is used as-is |
| `POST_EDIT_ENABLED` | `true` | kill switch for the LLM |
| `LLM_BATCH_SIZE` | `12` | max items per post-edit request; a bigger page is split and one failing chunk costs only itself |
| `OCR_ENGINE` | `lens` | `lens` or `vision` — which `OcrEngine` adapter serves `/v1/translate` |
| `VISION_MODEL` | *(reuses `LLM_MODEL`)* | vision model for `OCR_ENGINE=vision` |
| `CORS_ORIGINS` | `*` | comma separated |

The post-edit was verified against `agnes-3.0-flash` at `https://apihub.agnes-ai.com/v1`; any
OpenAI-compatible provider works because only `/chat/completions` is used.

### Two OCR engines

`OCR_ENGINE` picks the `OcrEngine` adapter behind `/v1/translate`:

| Adapter | Name | Needs | Shape |
|---|---|---|---|
| `LensOCR` | `lens` | nothing (Google Lens) | one proprietary round trip, OCR + translation |
| `VisionOcr` | `vision` | `LLM_API_KEY` (+ `VISION_MODEL`) | one chat completion with the crop as a data URL, strict JSON back |

`VisionOcr` exists so the provider is a config change: it posts to any OpenAI-compatible
`/chat/completions`, asks for `{"regions": [{s, t, box, dir}]}` and normalises whatever comes back
(pixel boxes are divided by the image size read from the PNG/JPEG header). Its failures — no key,
HTTP error, unreachable host, a reply with no regions — all surface as `EngineError`, so the API
answers the same way whichever adapter is behind it.

## Translation memory

Two levels, both per text region rather than per screenshot:

- **image hash** — the same crop returns the stored geometry and translations immediately (measured
  at 0 ms, no OCR call).
- **normalised source text** — `NFKC`, trimmed, lower-cased. Same series first, then any series, so a
  line translated once anywhere is reused. Confirmed (hand-edited) lines win over drafts.
- **`refresh: true`** on `/v1/translate` bypasses both caches: the engine and post-edit run again and
  `draft`/`refined` rows are overwritten in place (version +1, so other clients get a 409), while a
  `confirmed` row is never touched.

Schema: `series → images → segments`, plus `segment_history` (every hand edit is kept), `terms`,
`term_aliases`, `settings`, `metrics`. A v1 database is migrated in place and kept as
`segments_legacy`.

## Glossary and post-edit

Terms are per series (or global with `series_id: ""`), with aliases. They are injected into the
post-edit prompt as `source -> target`, together with the effective settings (`tone`, `sfx_style`, …)
resolved as: defaults < global < series < user. Hand-edited segments are marked `confirmed` and are
never overwritten by a later post-edit pass.

## Tests

```bash
cd server && .venv/Scripts/python -m pytest tests -q      # 72 tests
cd server && .venv/Scripts/python -m ruff check src tests
bash extension/tests/run-harness.sh                        # headless Chrome, 33 checks
bash extension/tests/run-chrome-load.sh                    # real Chrome + live server, 16 checks
node extension/tests/sse.test.js                           # live-sync frame parser, 9 checks
```

`run-chrome-load.sh` loads the unpacked extension through CDP, has its service worker open the
options page, and asserts a glossary term seeded over HTTP comes back rendered — so manifest
validity, host permission, transport and UTF-8 are covered end to end. It then opens and closes the
`/v1/events` stream through the worker and watches `/v1/ping`'s `subscribers` count go 1 → 0, which
is the only way to observe a long-lived stream from outside Chrome. `scripts/cdp_capture.mjs` is
the small CDP helper it uses (headless Chrome will not open a `chrome-extension://` URL any other
way).

The server suite covers the store (schema, migration, history, precedence, export), the Lens region
builder (geometry, direction, colours, pixel fallback), the service (both cache levels, padding,
refine) and the API. `pytest -m live` additionally hits the real provider and is skipped without
credentials.

The extension harness (`extension/tests/harness.html`) loads the real content scripts against a
stubbed `chrome.*`, drives a drag, and asserts box geometry, text fitting, the edit round-trip,
hide/show, accumulation and Esc. `extension/tests/preview.html` renders both overlay modes for
eyeballing; screenshots land in `extension/tests/out/`.

## Publishing

All work is on `main`. The token is used for the push only and then stripped from `.git/config`:

```bash
python scripts/pack_extension.py                                          # refresh site/panellingo-extension.zip
./scripts/push.sh https://github.com/<you>/panellingo.git ghp_xxx         # or prefix GITHUB_TOKEN=...
```

The script refuses to run on a dirty tree, so what lands on the remote is exactly what was committed.

## Layout

```
panellingo/
├── server/
│   └── src/panellingo/
│       ├── entrypoints/      api.py (FastAPI factory), cli.py (serve/translate/stats/export)
│       ├── core/            config, exceptions, events (SSE bus)
│       ├── infrastructure/  ocr/lens.py (adapter), llm.py (post-edit)
│       └── modules/translation/
│           ├── domain/      Box, EngineRegion, TextRegion, protocols
│           ├── service/     the use case: cache, refine, store
│           ├── repository/  store.py (schema v2, SQLite)
│           └── api/         routes, schemas
├── extension/
│   ├── background.js        capture + transport + settings
│   ├── content/             api, selection, capture, render, main
│   ├── options.html|js      settings and glossary editor
│   └── tests/               harness.html, preview.html, run-harness.sh
├── mobile/
│   ├── android/             :core (pure Kotlin/JVM) + :app (Room, ML Kit, Compose overlay)
│   └── ios/                 PanellingoKit (pure Swift) + app + Share Extension, XcodeGen project
├── site/                    landing page + packaged extension zip
├── deck/                    pitch deck (html → pdf)
└── docs/ARCHITECTURE.md
```

## Mobile

Both clients run OCR and translation fully on-device (ML Kit v2 / Vision + Translation framework),
keep a local translation memory, and treat the server as an optional sync target. Same region
contract, same dataset format — [docs/MOBILE.md](docs/MOBILE.md) holds the design and the honest
per-milestone status.

| | State | What proves it |
|---|---|---|
| [Android](mobile/android/README.md) | builds here | `mobile/android`: 73 `:core` tests + 26 app tests pass, `assembleDebug` yields a 110 MiB debug APK. Never run on a device: no emulator on this machine. |
| [iOS](mobile/ios/README.md) | authored, not compiled | 53 Swift files, 127 XCTest methods, XcodeGen project. No Xcode on this machine, so `.github/workflows/ios.yml` on `macos-15` is the verification gate. |

Build them:

```bash
cd mobile/android && ./gradlew :core:test test && ./gradlew :app:assembleDebug   # JAVA_HOME must be JDK 21
cd mobile/ios/PanellingoKit && swift test                                        # macOS only
```

## Scope

A reading aid for pages you already have access to. It does not republish material, does not touch
DRM, and only sends the crop you selected to the OCR engine.

Known gaps: one bubble per drag (no whole-page pass yet), and the server is local-only — there is
no hosted mode yet.
