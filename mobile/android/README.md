# Panellingo for Android

On-device reader for the Panellingo translation memory: share a page image from any reader or the
gallery, get the OCR + translation overlay painted on top of it. Nothing is uploaded unless you
configure a server.

```
share image ──▶ ML Kit OCR (JA/ZH model) ──▶ TM lookup (Room) ──▶ ML Kit translate (misses only)
                                                      │                     │
                                                      └── saved rows ────────┴──▶ Compose overlay
                                                                                 (box + angle + vertical)
                                              optional: PATCH /v1/segments, GET /v1/events (SSE)
```

Contract: the region model is the one the server already uses — `source`, `translation`,
`box{x,y,w,h,angle}` normalised 0..1, `writing_direction`, `alignment`, `status`, `version`
(`SPEC.md` §3, `server/src/panellingo/modules/translation/api/schemas.py`). The overlay renders boxes
the way `extension/content/render.js` does: normalised rectangle, rotation about the centre, detected
colours only when the pair is legible (WCAG AA), vertical regions drawn as character columns.

## Modules

| Module | Type | Contents |
|---|---|---|
| `:core` | plain Kotlin/JVM, no Android APIs | box/angle geometry, region + segment + term models, TM key derivation and cache ranking, JSONL/COCO serialisers, server wire JSON, SSE frame parser, image hash, WCAG contrast check |
| `:app` | Android application | Room mirror of the server schema, ML Kit OCR (`OcrEngine`) and translation (`Translator`) behind interfaces, share target, Compose overlay, OkHttp sync client with SSE, SAF export |

Both modules carry JVM unit tests (`:core` covers the pure logic, `:app` covers the pipeline with
fake engines/translators/memory and the entity↔domain mappers).

## Requirements

- JDK 17 or 21 (Gradle 8.11.1 does not run on JDK 25 — set `JAVA_HOME` accordingly)
- Android SDK with platform 35 and build-tools 34 or 35
- `ANDROID_HOME` (or `ANDROID_SDK_ROOT`) pointing at that SDK

`local.properties` is **not committed**. Either export the environment variable:

```bash
export ANDROID_HOME="$HOME/Android/Sdk"           # macOS/Linux
export ANDROID_HOME="C:/Users/you/AppData/Local/Android/Sdk"   # Windows
```

or create `mobile/android/local.properties` with forward slashes (backslash escaping is a common
source of `The filename, directory name, or volume label syntax is incorrect`):

```properties
sdk.dir=C:/Users/you/AppData/Local/Android/Sdk
```

## Build

```bash
cd mobile/android
./gradlew :app:assembleDebug        # debug APK
./gradlew :app:assembleRelease      # release APK (unsigned)
```

Output: `app/build/outputs/apk/debug/app-debug.apk`.

## Tests

```bash
cd mobile/android
./gradlew :core:test   # pure logic only, no Android SDK needed beyond the build itself
./gradlew test         # :core + :app unit tests (JVM)
```

There are no instrumented tests: the database DAOs, the ML Kit adapters and the Compose overlay need
a device (`connectedAndroidTest`) and are not exercised here.

## Install

```bash
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

Then either open **Panellingo** from the launcher, or share a page: in a reader/gallery app →
Share → *Panellingo overlay*. Multiple images (`ACTION_SEND_MULTIPLE`) are processed page by page.

## Configure the server URL

The app is complete without a server: OCR, translation memory and translation all run on device.

To sync with the FastAPI server:

1. Open the app, set **Server URL**, **Series id** and **Target language**, tap **Save**.
   - Emulator: `http://10.0.2.2:8000` (the default — the emulator's alias for your host)
   - Device on the same network: `http://192.168.1.20:8000`
   - HTTPS works too; plain HTTP is allowed by the debug build (no network-security-config pinning).
2. **Ping** shows engine, version and post-edit state (`GET /v1/ping`).
3. **Pull** imports `GET /v1/segments` + `GET /v1/terms` into the local database.
4. **Push edits** sends locally edited lines with `PATCH /v1/segments/{id}`; a `409` keeps the local
   text and flags the row for review instead of overwriting anything.
5. **Listen** subscribes to `GET /v1/events` and applies `segment` / `translated` frames live.

The URL is stored in `SharedPreferences` (`panellingo` / `server_url`); the default lives in
`SettingsStore.DEFAULT_SERVER_URL`.

## Export

**JSONL** and **COCO** buttons open the Storage Access Framework document picker and write the same
files the server's `GET /v1/export` returns (same field order for JSONL, same COCO skeleton and
`bbox` scaling from `images.width/height`), built by the serialisers in `:core`, so
`panellingo dataset` can read them. **Server JSONL** saves the server's own export instead.

## Permissions

`INTERNET` (optional sync) and `READ_MEDIA_IMAGES` (images passed through the share sheet). No
analytics, no crash reporting, no ad SDKs, no `SYSTEM_ALERT_WINDOW` overlay service. ML Kit may
download model files on first use; those are fetched by Google Play services, not by this app.

The merged manifest also carries two library-injected entries that this app cannot avoid without
breaking ML Kit: `ACCESS_NETWORK_STATE` (Play services connectivity checks around the model
download) and the signature-level `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` that `androidx.core`
adds for `registerReceiver`. Check the shipped list with:

```bash
$ANDROID_HOME/build-tools/35.0.0/aapt dump badging app/build/outputs/apk/debug/app-debug.apk | grep uses-permission
```

## Notes and limits

- The OCR models are unbundled ML Kit models: the first Japanese/Chinese page needs a network
  connection to fetch the model, afterwards it works offline. Translation models are downloaded per
  language pair on first use too.
- Script auto-detection runs the Japanese model first and retries with the Chinese model when a page
  yields no lines. Pin the script in `SettingsStore.sourceScript` if that guess is wrong.
- Korean has no OCR model in this build (ML Kit has no Korean text-recognition model).
- `angle` comes from ML Kit `cornerPoints`; a page photographed at a slant keeps its boxes tilted.
- The repo's server stays optional by design (`docs/MOBILE.md`): Lens is a server engine, the phone
  has its own OCR and translation.

## CI

The parent repository's GitHub Actions workflow can build this on `ubuntu-latest`:

```yaml
android:
  name: android (unit tests + debug APK)
  runs-on: ubuntu-latest
  steps:
    - uses: actions/checkout@v4
    - uses: actions/setup-java@v4
      with:
        distribution: temurin
        java-version: "21"
    - uses: android-actions/setup-android@v3
    - name: SDK packages
      run: sdkmanager "platforms;android-35" "build-tools;35.0.0"
    - name: Unit tests
      working-directory: mobile/android
      run: ./gradlew :core:test test --console=plain
    - name: Debug APK
      working-directory: mobile/android
      run: ./gradlew :app:assembleDebug --console=plain
```
