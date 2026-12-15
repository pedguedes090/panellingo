# Panellingo for iOS — app + Share Extension

Same product as the browser extension, on the device people actually read comics on.
Everything that can run on the phone does: Vision reads the page, Apple's Translation
framework translates it, SwiftData keeps the translation memory. The server is *optional* —
used only to pull a glossary or already-translated lines.

Design note and the reasoning behind the split are in [`docs/MOBILE.md`](../../docs/MOBILE.md);
the server contract is [`server/src/panellingo/modules/translation/api/`](../../server/src/panellingo/modules/translation/api/).

## Honest status

**None of this has been compiled on the machine it was written on.** That machine is a
Windows host with no Xcode and no Swift toolchain, so there is no way to build a `.app`,
run `swift test`, or even type-check a file here. What *is* checked:

- every type, property and function referenced across the three targets is declared
  somewhere in `mobile/ios/` (a symbol cross-reference pass, not a compiler);
- brace/paren/bracket balance and string-termination across all 53 Swift files;
- the two `Info.plist`s and both `.entitlements` parse as property lists;
- `project.yml` and `.github/workflows/ios.yml` parse as YAML;
- the pure logic is covered by 127 XCTest methods (about 450 assertions) that a macOS runner will execute.

`.github/workflows/ios.yml` is the workflow that turns "wrote it" into "it builds": it runs the
package tests, a Swift 6 language-mode build, and `xcodebuild` for the app plus the extension on
`macos-15`. Run it from the Actions tab (or `gh workflow run ios`).

Until that workflow is green on `macos-15`, treat everything below as *authored, not verified*.

## What is verified, and what is not

| Area | State | How it is proven |
|---|---|---|
| Box maths, angle threshold, Vision Y-flip | **tested** | `NormalizedBoxTests` |
| Writing-direction heuristic (CJK vertical vs horizontal) | **tested** | `WritingDirectionTests` |
| Overlay font fitting, rotated/vertical layout | **tested** | `OverlayLayoutTests` (synthetic metrics) |
| Translation-memory key = server `normalize_source()` (NFKC, trim, lowercase) | **tested** | `TranslationMemoryKeyTests` |
| JSONL (segments, pairs) and COCO export shapes, dedupe + `confirmed`-wins | **tested** | `ExportTests` |
| API Codable models against the real payload shapes | **tested** | `SchemaCodingTests` |
| Client request building, 409/404/502 mapping, SSE framing | **tested** | `PanellingoClientTests`, `SSEParserTests` |
| Pipeline: cache hit, dedupe of identical lines, one batch per page | **tested** | `RegionPipelineTests` |
| App Group handoff (write, list, ordering, atomicity, skip garbage) | **tested** | `AppGroupInboxTests` |
| Vision OCR on a real page | **not compiled** | needs a device/simulator; `VisionOcrEngine` |
| `TranslationSession` batching | **not compiled** | needs iOS 18 + a downloaded model |
| SwiftUI screens, share sheet, styling | **not compiled** | needs Xcode |
| Share Extension discovery by iOS | **not compiled** | needs an installed, signed build |

## Layout

```
mobile/ios/
├── PanellingoKit/                     Swift package: all the pure logic, no UIKit/SwiftUI
│   ├── Package.swift                  iOS 18 / macOS 14, Swift 5 language mode
│   ├── Sources/PanellingoKit/
│   │   ├── Geometry/NormalizedBox.swift       box + angle, clamping, union, padding,
│   │   │                                      Vision Y-flip, aspect-fit rect
│   │   ├── Geometry/WritingDirection.swift    direction/alignment/status enums + CJK heuristic
│   │   ├── Memory/TranslationMemoryKey.swift  NFKC/trim/lowercase key, MemoryHit
│   │   ├── Overlay/OverlayLayout.swift        font fitter + placement (rotation, vertical)
│   │   ├── Overlay/ColourContrast.swift       #rrggbb parsing, WCAG contrast gate
│   │   ├── Models/Region.swift                region / segment / term / series / image rows
│   │   ├── Models/JSONValue.swift             free-form payloads (/v1/stats, ack detail)
│   │   ├── API/Schemas.swift                  request + response models (snake_case keys)
│   │   ├── API/HTTP.swift                     transport protocol, URLSession transport, APIError
│   │   ├── API/PanellingoClient.swift         one method per route in routes.py
│   │   ├── SSE/SSEParser.swift                incremental frame parser + typed events
│   │   ├── Export/JSONLExport.swift           segments.jsonl and pairs.jsonl
│   │   ├── Export/COCOExport.swift            coco.json identical in shape to the server's
│   │   ├── Share/AppGroupInbox.swift          staged, atomic page handoff
│   │   ├── Pipeline/RegionPipeline.swift      OcrEngine / Translator / memory protocols + cascade
│   │   └── Support/ContentHasher.swift        SHA-256 hex (same digest as images.hash)
│   └── Tests/PanellingoKitTests/              12 files, 127 tests — the CI gate
├── Shared/                            compiled into the app *and* the extension
│   ├── AppGroup.swift                 group.com.pedguedes.panellingo, inbox accessor
│   └── ImageDownscaler.swift          2000 px long edge, PNG re-encode
├── Panellingo/                        the app (SwiftUI)
│   ├── PanellingoApp.swift, RootView.swift
│   ├── Info.plist, Panellingo.entitlements
│   ├── Library/LibraryView.swift      series list, Photos/Files import, shared-page banner
│   ├── Library/SeriesView.swift       pages of one series
│   ├── Library/SheetView.swift        reader: page + overlay, toggle, close, edit
│   ├── Models/PersistenceModels.swift SwiftData: series -> images -> segments + terms
│   ├── Models/TranslationMemoryStore.swift  TM lookup, writer, reader
│   ├── Overlay/…                      overlay container, box, measurer, display model
│   ├── Pipeline/VisionOcrEngine.swift VNRecognizeTextRequest behind `OcrEngine`
│   ├── Pipeline/AppleTranslator.swift TranslationSession behind `Translator`
│   ├── Pipeline/SheetProcessor.swift  downscale -> hash -> OCR -> TM -> store
│   ├── Export/…                       JSONL/COCO/pairs/glossary to Files or the share sheet
│   ├── Settings/SettingsView.swift    language, series, optional server
│   └── Support/…                      AppStore container, ImageStore, ServerSync, SettingsKey
├── PanellingoShare/                   the Share Extension
│   ├── ShareViewController.swift      accepts images, downsizes, enqueues, reports
│   ├── Info.plist                     NSExtensionActivationSupportsImageWithMaxCount = 20
│   └── PanellingoShare.entitlements
├── project.yml                        XcodeGen: two targets + the package tests
│   (the macOS workflow lives at .github/workflows/ios.yml)
└── README.md                          this file
```

## Build it

Requirements: macOS with Xcode 16 or newer (iOS 18 SDK), and XcodeGen.

```bash
brew install xcodegen

# 1. The pure logic, on the Mac itself — this is the fast loop:
cd mobile/ios/PanellingoKit
swift test

# 2. The Xcode project, generated from project.yml (the project is not committed):
cd ..
xcodegen generate

# 3. Open and run:
open Panellingo.xcodeproj
```

Pick a development team in the *Panellingo* target (signing) — the App Group
`group.com.pedguedes.panellingo` must be enabled for **both** the app and the extension, on
the same team, or `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)` returns
nil and the Share Extension reports "shared container is unavailable". Bundle ids:
`com.pedguedes.panellingo` and `com.pedguedes.panellingo.share`.

Try it on a device or in the simulator:

1. Import a page (Photos/Files) or share one from Photos/Safari to *Panellingo*.
2. The first translation asks to download the target language model.
3. Tap a bubble to see the recognised source line; long press to correct it. A correction
   is stored as `confirmed` and wins over machine drafts forever after.
4. Export from the toolbar: JSONL segments, deduplicated pairs, the glossary, or COCO.

## Contract mapping (why this can share a dataset with the server)

| Server | iOS |
|---|---|
| `segments.box_json` `{x,y,w,h,angle}` normalised 0..1, y down | `NormalizedBox`; Vision boxes flipped with `fromVision(x:y:w:h:)` |
| `normalize_source()`: NFKC, strip, lower | `SourceNormalizer.normalize`, `TranslationMemoryKey` |
| `writing_direction`: `horizontal`/`vertical` | `WritingDirection`; Vision gives none, so `WritingDirectionHeuristic` decides (tall, space-free CJK) |
| `status`: `draft` / `refined` / `confirmed` | `RegionStatus`; a hand edit sets `confirmed` and bumps `version` |
| `images.hash` = SHA-256 of the bytes | `ContentHasher.sha256Hex` over the stored PNG, used as the image cache key |
| `GET /v1/export?format=jsonl` | `JSONLExport.segments` (same keys, newline-terminated) |
| `pairs.jsonl` from `panellingo dataset` | `JSONLExport.pairs` (same dedupe: confirmed wins, blank rows dropped, sorted by series then source) |
| `GET /v1/export?format=coco` | `COCOExport` (same `bbox` scaling by image size, two-decimal rounding) |
| 409 on `PATCH /v1/segments/{id}` | `APIError.conflict`; the local text is kept and the row is flagged `needsReview` |

The device's SwiftData store is the source of truth; server sync is best-effort and read-mostly
(`ping`, `terms`, `segments`). A hand edit on a row that came from the server is pushed with the
version the server last returned.

## CI on a macOS runner

`.github/workflows/ios.yml`, three jobs, all on `macos-15`:

| Job | Command | Proves |
|---|---|---|
| `package` | `swift test --parallel` in `mobile/ios/PanellingoKit` | the pure logic on the host platform |
| `package` | `swift build -Xswiftc -swift-version -Xswiftc 6` | Swift 6 language-mode cleanliness (Sendable) |
| `app` | `xcodegen generate` then `xcodebuild build -project Panellingo.xcodeproj -scheme Panellingo -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | app + extension compile and link against the package |
| `kit-on-simulator` | `xcodebuild test -project Panellingo.xcodeproj -scheme PanellingoKit -destination 'platform=iOS Simulator,name=iPhone 16,OS=latest' CODE_SIGNING_ALLOWED=NO` | the same tests pass for the iOS SDK, not only macOS |

Scheme names: `Panellingo` (app + extension) and `PanellingoKit` (package test bundle).
Destinations: `generic/platform=iOS Simulator` for the build, `platform=iOS Simulator,name=iPhone 16,OS=latest`
for the tests — adjust the device if the runner image changes (`xcrun simctl list devices available`).

`CODE_SIGNING_ALLOWED=NO` is set because CI has no team; the App Group entitlement is then
not exercised, so the share-extension handoff can only be verified on a signed build.

## Things that will need attention on a real Mac

1. **`TranslationSession` batching** (`Pipeline/AppleTranslator.swift`) — the queue works around
   the session only being available inside `.translationTask`; if the first batch ends without
   invalidating, the next one re-triggers via `Configuration.invalidate()`. Watch it under a
   cancellation (dismissing the sheet mid-translation).
2. **Vision language list** (`Pipeline/VisionOcrEngine.swift`) — `recognitionLanguages` is a hint
   while `automaticallyDetectsLanguage` is on; a page of vertical Japanese may still come back
   horizontal if the model disagrees, which is exactly what `WritingDirectionHeuristic` covers.
3. **Overlay measurement** (`Overlay/TextMeasurer.swift`) uses UIKit `boundingRect` while SwiftUI
   draws with `Text`; the fitter's one-point slack absorbs the difference, but a bubble that hugs
   its content is worth a look on device.
4. **Extension memory**: only downscaling happens in the extension by design; OCR runs in the app.
