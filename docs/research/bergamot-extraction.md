# Bergamot extraction study (READ ONLY; nothing modified, nothing built or run)

Paths: B = `~/Projects/The Browser`, P = `~/Projects/Plain`. "BC" = `B/Sources/BrowserCore`.

## 1. How the engine runs

There are two hosting variants of one engine. In both, Marian-NMT is compiled to WASM (bergamot-translator **v0.4.9**, npm `@browsermt/bergamot-translator`, per `BC/Resources/Extensions/bergamot/ATTRIBUTION.txt`) and runs inside a **dedicated Web Worker**. It is single-threaded (no SharedArrayBuffer or COOP/COEP) and uses the fallback int8 GEMM (`useNativeIntGemm:false`). Neither variant uses native C++ or JavaScriptCore directly from Swift.

**The Browser (iOS, native Swift host):**
- `BergamotEngineHost` (`BC/Translation/Bergamot/BergamotEngineHost.swift`, `@MainActor`, NSObject) owns **one hidden 1x1 `WKWebView`**.
- The web view loads `bergamot-asset://engine/engine.html` (lines 102-109).
- `engine.html` creates `new Worker("translator-worker.js")` and exposes `window.__bergamot = {ping, ensureModel, translate, loadedPairs}`.
- Swift to JS goes through `webView.callAsyncJavaScript("return await window.__bergamot.translate(pairs, texts);", arguments:..., contentWorld:.page)` (lines 38-49).
- The page talks to the worker with `postMessage({id,name,args})` and gets back `{id,result|error}`. ArrayBuffers are transferred (`collectBuffers`).
- JS to Swift is a `WKScriptMessageHandler` named `bergamotLog`. It is log-only: it forwards JS errors, unhandled rejections and worker errors to `AppLogger.translation`. Results do not come back through it.
- `BergamotAssetSchemeHandler` (`WKURLSchemeHandler`, scheme `bergamot-asset`) serves everything same-origin, so there is no CORS and no `file://` sandbox. It also supplies the `application/wasm` MIME type that `instantiateStreaming` needs.
  - `/engine.html`, `/translator-worker.js`, `/bergamot-translator-worker.{js,wasm}` come from `Bundle.module`. The lookup tries `Extensions/bergamot`, then `bergamot`, then the bundle root (lines 95-100).
  - `/models/<pair>/{model.bin,lex.bin,vocab.spm,quality.bin}` come from disk through `LanguagePackStorage.fileURL`.
  - Files are read off-main with `.mappedIfSafe` and delivered on main. An `active` Set guards against messaging a stopped task.
- **Threading:** Swift is on the main actor. The WASM runs in the worker thread inside WebKit's WebContent process. Boot is single-flighted through `bootTask` and re-bootable after failure via `teardown()`.
- **iOS detail (lines 84-100):** the web view is attached to the key window (alpha 0.01, no interaction, sent to back). A detached WKWebView gets JS-throttled by iOS, which caused a "partial page" bug where later batches stalled. On macOS (tests) it runs detached.
- `engine.html` keeps an LRU of resident models (`MAX_RESIDENT = 3`) and frees evicted ones with `freeTranslationModel`.
- Pivot is `translateViaPivoting` inside `translator-worker.js` (`B/.../bergamot/translator-worker.js` ~line 410), used when `models.length > 1`.
- Default model config (lines 328-353): `beam-size 1`, `gemm-precision int8shiftAlphaAll`, `workspace 128`, `mini-batch-words 1024`, `max-length-factor 2.0`.
- Requests use `html:false` (plain text per DOM text node).

**Plain (Safari Web Extension, no Swift host):**
- `P/TranslateExtension/Resources/scripts/engine.js` (`PlainEngine`) starts `new Worker("engine/translator-worker.js")` from the extension's **background page**, using the same `{id,name,args}` protocol. The page-facing Swift host does not exist.
- The queue serialises calls. `MAX_RESIDENT = 2` (one pivot). The worker is **terminated after 45 s idle** (`IDLE_MS`) to return memory to Safari. The restart cost is recorded only as "~0.3 s" in a comment (`engine.js` header, UNCONFIRMED by measurement).
- `P/TranslateExtension/Resources/scripts/models.js` downloads models in JS and stores them in IndexedDB.
- The manifest CSP is `script-src 'self' 'wasm-unsafe-eval'` (`P/TranslateExtension/Resources/manifest.json`).

## 2. Public Swift API surface and lift difficulty

All code is in `BC/Translation/Bergamot/` (6 files, about 28 KB), plus 4 engine resources.

**Public or API types:**
- `protocol BatchTranslationEngine: AnyObject` (`@MainActor public`)
  - `canTranslate(from: Locale.Language?, to: Locale.Language) async -> Bool`
  - `translateBatch(_ texts:[String], from:Locale.Language?, to:Locale.Language, onChunk:(@MainActor ([String:String])->Void)?) async throws -> [String:String]`
- `enum BergamotError: Error, Sendable { unsupportedPairing, notInstalled, engineUnavailable, badResponse, downloadFailed(String), checksumMismatch(String) }`
- `@MainActor public final class BergamotTranslationService: BatchTranslationEngine, ObservableObject`
  - `init(packManager:)`. It chunks 24 segments per worker round trip (`chunkSize`), dedupes, and `ensureInstalled` for each leg before translating.
- `@MainActor public final class LanguagePackManager: ObservableObject`
  - `@Published states: [String: PackState]` (`idle`, `downloading(Double)`, `installed`, `failed`)
  - `storage`
  - `ensureInstalled(_ pair:) async throws`
- `public enum BergamotModelCatalog`: `recordsURL`, `attachmentsBaseURL`, `File {model, lex, vocab, quality}`, `legs(from:to:) -> [String]?`
- `public struct RemoteSettingsModelRecord`, `RemoteSettingsModelResponse` (Decodable)
- `public struct LanguagePackStorage`: `root`, `directory(for:)`, `fileURL(pair:file:)`, `isInstalled(_:)`, `remove(_:)`
- **Internal, but tests use them via `@testable`:** `BergamotEngineHost` (`translate(pairs:texts:)`), `BergamotAssetSchemeHandler`.

**Dependencies outside the Translation folder (complete list):**
1. `import BrowserUtilities`, used only for `AppLogger.translation` (3 call sites: `LanguagePackManager.swift:99`, `BergamotEngineHost.swift:118` and `:134`). `AppLogger.translation` is `os.Logger(subsystem:, category:"Translation")` (`B/Sources/BrowserUtilities/Logger.swift:30-31`).
2. `Bundle.module` in the scheme handler (line 96). This ties it to the BrowserCore resource bundle and the `Extensions/bergamot` path.
3. System frameworks: Foundation, CryptoKit, WebKit, UIKit (conditional), Combine through `ObservableObject`.
- No reference to Translator, TranslationCache, or any other BrowserCore type. `grep` finds the only non-Bergamot users: `B/App/BrowserApp.swift:241-262` (constructs `LanguagePackManager()` and `BergamotTranslationService`, passes it as `Translator(batchEngine:)`), and the tests.
- The coupling to `Translator` is by seam only: `Translator.swift:117,130,135` holds `batchEngine: BatchTranslationEngine?`, and `translatePageSegments` (~line 612) calls `canTranslate` and `translateBatch`. `Translator` also maps `BergamotError` into `lastBergamotError`.

**Lift verdict: easy, roughly 1 day.**
- **Move as-is:** `LanguagePack.swift`, `LanguagePackManager.swift` (after the logger swap), `BergamotTranslationService.swift`, `BatchTranslationEngine.swift`, `BergamotEngineHost.swift`, `BergamotAssetSchemeHandler.swift`, plus the 4 bundled files (`engine.html`, `translator-worker.js`, `bergamot-translator-worker.{js,wasm}`) and `ATTRIBUTION.txt`.
- **Seams needed:**
  - (a) Replace `AppLogger.translation` with a package-local `os.Logger`, or an injected closure.
  - (b) Change `Bundle.module` to the new package's `Bundle.module`, with the subdirectory lookup adjusted to the new resource layout.
  - (c) Make `BergamotEngineHost.translate` public, or put a public `BergamotTranslating` facade in front of it, so the share extension and tests don't need `@testable`.
  - (d) `UIApplication.shared` (`BergamotEngineHost.swift:92`) is **unavailable in app extensions** (see section 6). It needs an injected view-hosting strategy.
  - (e) `URLSession.shared` is hard-coded in the pack manager, so injection is needed for tests.
  - (f) Move `LicenseInventory` entries and `NOTICES.txt` content (section 5).
- **Not extractable as-is:** `Translator.swift` (37 KB) and `OnDeviceTranslationService` (Apple Translation) stay in The Browser. `TranslationView.swift`, `TranslationCache.swift`, `APITranslationService.swift` and `TranslateCollectScript.swift` are page-translation specific and out of scope.

## 3. Model handling

- **Source (same in both apps):**
  - Catalogue: `https://firefox.settings.services.mozilla.com/v1/buckets/main/collections/translations-models/records` (Firefox Remote Settings, collection `translations-models`).
  - Files: `https://firefox-settings-attachments.cdn.mozilla.net/` + `attachment.location`.
  - Constants are at `B/.../LanguagePack.swift:22-25` and `P/.../scripts/models.js` (`RECORDS_URL`, `ATTACHMENTS`).
  - The plan doc (`B/docs/plans/self-hosted-translation-bergamot.md`) originally targeted the `bergamot-models-sandbox` GCS bucket and recommended self-mirroring because the repo was reportedly archived Dec 2025. The code moved to Remote Settings instead. The doc is stale on this point, and the `LanguagePackManager.swift` header and `ATTRIBUTION.txt` still say "bergamot-models-sandbox".
- **Record schema:** per record `fromLang`, `toLang`, `fileType` (`model|lex|vocab|srcvocab|trgvocab`), `last_modified`, `attachment{hash(sha256 hex), location}`. Every field is optional in the Swift decoder, so one malformed record cannot break the whole list.
- **File selection (`filesFor`, lines 107-126):** for a pair, take the newest `last_modified` record of each of `model`, `lex`, `vocab`. If any is missing the pair throws `unsupportedPairing`. This excludes split-vocab (`srcvocab/trgvocab`) pairs, i.e. CJK targets. Plain's `languages.js` states "translating INTO Japanese or Chinese ... not offered yet".
- **Formats:** `model.bin` (Marian int8 intgemm), `lex.bin` (shortlist), `vocab.spm` (SentencePiece), optional `quality.bin`. On-disk names are canonical regardless of upstream filenames, and the engine page loads them via `fetch` to ArrayBuffer to `loadTranslationModel`.
- **Pair keys:** 4 chars (`daen`, `enes`). `legs()` only accepts 2-letter codes (`LanguagePack.swift:45`). `zh-Hans` and `zh-Hant` are not handled in Swift (they fall back). `legs()` is optimistic and the live records are the real gate.
- **Pivot:** `from!=en && to!=en` gives `[from+"en","en"+to]` (`LanguagePack.swift:46-48`), executed by `translateViaPivoting`. Plain does the same in JS (`languages.js` `legs()`).
- **Download:**
  - On demand through `LanguagePackManager.ensureInstalled`. Concurrent calls for a pair share one Task (`inflight`), and the records list is single-flight cached **in memory only** (no persistence, no TTL, so re-fetched each launch).
  - Each file is fetched with `URLSession.shared.download`, then loaded entirely into `Data` and SHA-256 hashed with CryptoKit (`LanguagePackManager.swift:79-88`). A mismatch throws `checksumMismatch`.
  - Files go to `<root>/.tmp-<pair>/`, then an atomic `moveItem` promotes them to the final dir. `isExcludedFromBackup` is set. Progress is `files done / total` (coarse, 3 steps, not byte-level). No resume or cancel API and no Wi-Fi-only policy.
  - Plain's JS version is byte-level (`record.size`) and streams chunks.
- **Cache location:**
  - The Browser: `Application Support/BergamotModels/<pair>/` (`LanguagePack.swift:90`), with a `temporaryDirectory` fallback.
  - Plain: IndexedDB `plain-models` / `files`, keyed by **sha256**, so content-addressed with dedupe and no per-pair delete UI. Records are cached in `storage.local` for 7 days (`RECORDS_MAX_AGE_MS`).
- **Deletion:** `LanguagePackStorage.remove(_ pair:)` deletes the directory. The Browser has no UI wiring it (`grep` shows none outside the package). Plain has no delete function.
- **Sizes recorded:** the plan doc says about 14 MB per direction gzipped, and `LanguagePackManager`/`LanguagePack` comments say about 20 MB per pair (`B/.../LanguagePack.swift:14-15`). `BergamotEngineSmokeTests` and the plan mention about 21-22 MB for da to en. `P/README.md` says the en to de models are about 37 MB (`APP_STORE`-era test doc). Plain stores `attachment.size` in its cache, so per-pair sizes are available at run time. **No static per-pair size table exists.** UNCONFIRMED: exact per-pair sizes for the full catalogue (they must be read from the live records).
- The plan's "gunzip" step is **not implemented** in the Swift manager (files are used as downloaded). Treat the plan as design intent only.

## 4. The Browser vs Plain (canonical recommendation)

| Aspect | The Browser | Plain |
|---|---|---|
| Host | Native Swift: WKWebView + scheme handler + Swift pack manager | Extension background page, pure JS |
| Worker | `translator-worker.js` unmodified (uses `instantiateStreaming`) | Same file with one patch: `response.arrayBuffer()` then `WebAssembly.instantiate` (WebKit extension files lack `application/wasm`), header comment added. Applied by `P/scripts/sync-page-scripts.sh:153-168` with asserts that fail if upstream changes |
| WASM / glue | `bergamot-translator-worker.{wasm,js}` | **Byte-identical** (`cmp` confirmed for both, 5,174,294 and 80,474 bytes) |
| Models | Application Support files, SHA-256 verified, atomic promote | IndexedDB by hash, SHA-256 verified, byte progress, 7-day records cache, loopback-only test override |
| Resident models | LRU 3 | LRU 2, plus 45 s idle worker teardown |
| Languages | any 2-letter pair (optimistic) | explicit lists (`languages.js`: 56 targets, 58 sources, incl. `ja`, `zh-Hans` sources) with a `normalize` aliasing map (`no` to `nb`, `iw` to `he`, etc.) |
| Tests | `BergamotEngineSmokeTests` | `Tests/TranslateEngineTest.swift` plus `scripts/test-translate.sh` (26 checks, caches en to de models in `~/Library/Caches/PlainTests/ende`) |
| Licences | `NOTICES.txt` (874 lines), `LicenseInventory`, 3 tests | `engine/LICENSES.txt` generated from The Browser's NOTICES, with the modification stated |

**What The Browser has that Plain lacks:** the native Swift API and typed `BatchTranslationEngine` seam, per-chunk streaming (`onChunk`), dedupe, atomic disk promote, backup exclusion, the iOS key-window attach fix, the log bridge, the licence inventory and tests, an `ObservableObject` progress model.

**What Plain has that The Browser lacks:** byte-level download progress, `size` capture, cached catalogue with TTL, idle teardown (memory give-back), LRU of 2, normalize/alias map, explicit language lists, a hash-keyed dedupe store, an end-to-end test in WebKit's extension engine, and the WASM-from-ArrayBuffer variant.

**Recommendation: The Browser is canonical** (Plain itself says it "borrows" The Browser's scripts and syncs from it, `P/project.yml` header and `sync-page-scripts.sh`). It is the only Swift implementation and the source of truth for the engine files. **Port from Plain into the package:**
- The idle teardown (needed for extensions).
- LRU 2 as a configurable cap.
- The records TTL cache with persistence.
- Byte-level progress through `attachment.size`.
- The `normalize` alias map.
- The ArrayBuffer-instantiate patch as a build variant. It is probably unnecessary under `WKURLSchemeHandler`, which sets the MIME type itself, but is harmless. UNCONFIRMED.

## 5. Licences and attribution

**What ships and where it is surfaced (The Browser):**
- `B/Sources/BrowserCore/Resources/Extensions/NOTICES.txt` (874 lines), declared as `.copy("Resources/Extensions/NOTICES.txt")` in `B/Package.swift`. Its comment says shipping without it "distributes MIT/Apache/MPL code with no accompanying notice".
- The Bergamot section (~lines 411-430) reads "Bergamot Translator — Mozilla Public License 2.0 (Copyright Mozilla and contributors)". It says the engine is "bundled unmodified from @browsermt/bergamot-translator v0.4.9" and links the repo. It also covers the Firefox Translations models (MPL-2.0, (c) Mozilla and contributors, `github.com/mozilla/firefox-translations-models`). It states the MPL section 3.2 source-availability pointer, then gives the full MPL-2.0 text (from ~line 431).
- Separate sections give the full MIT text for Marian-NMT (copyright Marcin Junczys-Dowmunt, University of Edinburgh, Adam Mickiewicz University) and intgemm/gemmology, and the Apache-2.0 text for SentencePiece (Google).
- `B/Sources/BrowserCore/Resources/Extensions/bergamot/ATTRIBUTION.txt` is a short per-folder notice that names the models source as "bergamot-models-sandbox" (stale vs the Remote Settings URLs in code).
- `B/Sources/BrowserCore/Legal/LicenseInventory.swift` lists 5 entries (name, licence, purpose, URL): Bergamot Translator (MPL-2.0), Marian-NMT (MIT), intgemm/gemmology (MIT), SentencePiece (Apache-2.0, (c) Google), Firefox Translations models (MPL-2.0, (c) Mozilla). This feeds the About > Open-Source Licenses screen.
- `LicenseNotices.swift` loads `NOTICES.txt` from `Bundle.module` with fallback paths and a text fallback that never crashes. It backs the "Full Licence Texts" screen (per the `Package.swift` comment).

**Tests (B/Tests/BrowserCoreTests/):**
- `LicenseNoticesTests.swift`:
  - `testNoticesFileIsActuallyBundled`.
  - `testEveryNoticeRequiringComponentAppearsInTheNotices`. Every MIT/Apache/MPL component in the inventory must be named in NOTICES.txt.
  - `testNoticesContainTheActualLicenceBodies` (MIT, Apache 2.0, MPL strings).
  - `testMPLSourceAvailabilityIsStated` (`bergamot-translator` and `firefox-translations-models` must appear).
  - `testCopyrightHoldersAreNamed` (includes "Mozilla", "Marcin Junczys-Dowmunt", etc.).
- `AILanguageAndLicenseTests.swift` `testLicenseInventoryCreditsBergamotTranslationEngine` (line 41).

**Plain:** `P/TranslateExtension/Resources/engine/LICENSES.txt` is **generated** from The Browser's NOTICES.txt by `sync-page-scripts.sh` (lines 114-150). It states the one modification to `translator-worker.js` and that the modified file ships as source in the same folder, which is how MPL file-level obligations are met. The `P/APP_STORE.md` checklist (line 125) records it. I found no licence-specific test in Plain beyond the shell asserts that fail if upstream text changes. UNCONFIRMED: whether `P/Tests` covers LICENSES.txt.

**MPL implication for the package:** MPL-2.0 is file-level copyleft. Files that are unmodified upstream (the WASM and glue JS) need only the notice and source pointer. Our `translator-worker.js` (adapted from the upstream test page) and any modified MPL files must stay MPL-2.0 and have their source available. The package's own Swift code can stay MIT/Apache-2.0, but keep the MPL-licensed resource files in a clearly separated directory with their own LICENSE.

## 6. Memory and platform constraints

**Recorded:**
- The Browser plan doc: cap on resident models "~150-250 MB" RAM, and risk 2 "unload on memory pressure, LRU-cap resident pairs to 1-2". The shipped `MAX_RESIDENT` is 3 in `engine.html`, so the code is looser than the plan. No jetsam or memory-pressure handling exists in the Swift code. Boot recovery exists only for a failed boot, and the plan's "re-bootable if the web content process is jettisoned" has no `webViewWebContentProcessDidTerminate` handler in `BergamotEngineHost` (UNCONFIRMED by absence in the file read, which has no such delegate method).
- Plain `engine.js` header says "a loaded engine with one model uses a few hundred MB" (a comment, not a measurement).
- iOS: `BrowserApp.swift:241-246` says "available on every iOS the app supports (17.4+)", while `Package.swift` declares iOS 18.4. The plan doc's WASM-SIMD risk and iOS 16.4 floor are noted.
- The plan flagged **WASM-SIMD correctness on JavaScriptCore as the highest risk, needing an on-device byte-check**. `BergamotEngineSmokeTests` runs the real engine on macOS JSC only and skips unless model files are staged in a hard-coded scratchpad path. The code has an "unverified device-arch JSC-SIMD" note. B's `ui-bug-fixes.md` line 103 records a manual run: offline EN to FR full-page translation worked via Bergamot "· offline" (a result on a tested build, device not stated).
- Cold-start and latency: the plan lists "record before/after latency (cold vs warm)" as a milestone, but **no number is recorded** in the files I read. Plain's test prints "page turns German (x s, includes first model load)" at runtime, not stored.

**Platform constraints that affect the writing assistant (analysis, not recorded facts):**
- `UIApplication.shared` is unavailable in app extensions, so the current key-window attach trick in `BergamotEngineHost` will not compile under `APPLICATION_EXTENSION_API_ONLY`. The share extension needs another host strategy. UNCONFIRMED whether a detached WKWebView in a share extension suffers the same JS throttling the code documents.
- WKWebView in a **share extension** is allowed in principle, but the extension memory limit is low and not documented as a fixed number by Apple. UNCONFIRMED, must be measured.
- **Keyboard extensions:** the tight memory cap makes loading a WKWebView plus WASM and a ~20 MB model a likely jetsam risk. Run only fast checks there and keep translation in the app or share extension. This matches the request. UNCONFIRMED by measurement.
- Plain's design (background page that terminates its worker after 45 s idle) is proof that the engine can live under Safari-managed memory, but it shows nothing about keyboard or share extensions.
- macOS: the engine runs fine detached on macOS (the test path), and Plain targets macOS 15. The existing tests use macOS CLI JSC.

**Still needs measuring (none of it exists today):**
1. WebContent-process peak RSS with 1, 2 and 3 resident models, on iOS and macOS.
2. Cold start (create web view, boot worker, instantiate WASM, load model) vs warm, p50 and p95.
3. Translation throughput (segments/s, tokens/s) for en-de and da-en on real iPhone hardware.
4. WASM-SIMD output correctness on a physical device at the minimum iOS version.
5. Share-extension viability: WKWebView creation, detached JS throttling, and jetsam ceiling.
6. Process-termination recovery (`webViewWebContentProcessDidTerminate`).
7. Per-pair on-disk and download sizes for the pairs we will support.
8. Cost of fully reading each model into `Data` for hashing (`LanguagePackManager.swift:84-85`), which is a memory spike of the whole file.

## 7. Proposed package shape

Name: `BergamotKit` (a local SPM package inside the new repo, e.g. `<this repo>/Packages/BergamotKit`). Tools-version 5.10 to match The Browser (it already compiles iOS 18.4 and macOS 14, so it is adoptable). Platforms: iOS 17, macOS 14, to be lowered only if WebKit and `callAsyncJavaScript` still work (UNCONFIRMED).

**Targets and products**
- `BergamotModels` (pure Foundation, no WebKit, no resources). Contains `BergamotModelCatalog`, `RemoteSettingsModelRecord`, `LanguagePackStorage` (adds a configurable root so an App Group container can be shared between the app, a share extension and the keyboard), `LanguagePackManager` (inject `URLSession`, a logger, a records TTL cache, byte-level progress, cancel, delete, per-pair size). This target is safe for keyboard-extension linking, since it contains no WASM and no WebKit.
- `BergamotEngine` (WebKit). Contains `BergamotEngineHost`, `BergamotAssetSchemeHandler`, `BergamotTranslationService`, a view-hosting abstraction (`EngineViewHost` with an iOS key-window implementation, a detached implementation for extensions and macOS), idle teardown, memory-warning unload, and a `webViewWebContentProcessDidTerminate` handler. Depends on `BergamotModels`.
- `BergamotResources` (resources only), with `engine.html`, `translator-worker.js`, `bergamot-translator-worker.{js,wasm}`, `ATTRIBUTION.txt`, and the licence texts as `.copy` (never `.process` the wasm, as `B/Package.swift` already does). It isolates MPL material so it carries its own `LICENSE-MPL-2.0` and clear provenance.
- `BergamotLicenses`: `LicenseNotices`-style loader plus the 5 inventory entries, exposed as data, so the host app merges them into its own SBOM screen.
- Products: `BergamotModels`, `BergamotEngine` (re-exports the others). Keep a test target `BergamotKitTests` (ported smoke tests with a configurable models path via an env var instead of the hard-coded scratchpad, license tests, catalogue-parsing tests with canned JSON).

**Public API (sketch)**
```swift
public protocol BatchTranslationEngine: AnyObject { /* unchanged from B */ }
public enum BergamotError: Error, Sendable { /* unchanged + cancelled, memoryPressure */ }
public struct BergamotConfiguration { storageRoot: URL?; maxResidentModels: Int; idleTeardown: Duration?; logger: ... }
@MainActor public final class LanguagePackManager: ObservableObject { ... }   // + pairs(), size(of:), remove(_:), progress bytes
@MainActor public final class BergamotTranslationService: BatchTranslationEngine { init(config:, packManager:) }
public enum BergamotLanguages { normalize(_:), legs(from:to:), supported(from:), supported(to:) }   // ported from Plain languages.js, kept in sync with catalogue
```

**Adoption by the existing apps (later, without changing them now):**
- **The Browser:** add the package dependency, delete `Translation/Bergamot/*`, `Resources/Extensions/bergamot/*` and its `.copy`, change `BrowserApp.swift:241-246` to `import BergamotEngine`. `Translator.swift` stays untouched because `BatchTranslationEngine` keeps the same name and signature. `LicenseInventory.components` gets `BergamotLicenses.entries` appended and `NOTICES.txt` remains (or composes the package text). The seam is lowest-risk if the protocol keeps its current shape.
- **Plain:** the extension is JS-only, so the package cannot be linked directly. Adoption means `sync-page-scripts.sh` copies the engine files from `BergamotKit/Sources/BergamotResources` instead of from The Browser, and `LICENSES.txt` is generated from the package's licence file. Plain can keep `models.js` and `engine.js`. A longer-term option is to give Plain a native Swift model download path through the shared App Group (`APP_GROUP_ID_*` in `P/project.yml`) so both apps share one model cache (UNCONFIRMED feasibility: the WebKit extension would need a way to read those files, for example through the native handler).

**Do first, in the new repo, before any extraction work:**
1. A spike measuring items 1-5 from section 6 on a real iPhone, a share extension and a macOS menu bar app.
2. Decide the keyboard-extension rule: the keyboard links only `BergamotModels` (to list or trigger downloads) and hands translation off to the app or share extension through the App Group.

## Files read (key references)
- `B/Sources/BrowserCore/Translation/Bergamot/{BergamotEngineHost,BergamotAssetSchemeHandler,BatchTranslationEngine,LanguagePack,LanguagePackManager,BergamotTranslationService}.swift`
- `B/Sources/BrowserCore/Translation/Translator.swift` (lines 117-135, 595-645)
- `B/Sources/BrowserCore/Resources/Extensions/bergamot/{engine.html,translator-worker.js,ATTRIBUTION.txt}`
- `B/Sources/BrowserCore/Resources/Extensions/NOTICES.txt` (lines 411-431)
- `B/Sources/BrowserCore/Legal/{LicenseInventory,LicenseNotices}.swift`
- `B/Package.swift`, `B/App/BrowserApp.swift:236-262`
- `B/Tests/BrowserCoreTests/{BergamotEngineSmokeTests,LicenseNoticesTests,AILanguageAndLicenseTests}.swift`
- `B/docs/plans/self-hosted-translation-bergamot.md`, `B/docs/plans/full-audit-2026-08-04.md` (lines 198-210, 694, 860-870)
- `P/TranslateExtension/Resources/{manifest.json,scripts/models.js,scripts/engine.js,scripts/languages.js,scripts/background.js,engine/LICENSES.txt}`
- `P/scripts/sync-page-scripts.sh` (lines 91-170), `P/scripts/test-translate.sh`, `P/Tests/TranslateEngineTest.swift`, `P/project.yml`, `P/README.md`, `P/APP_STORE.md`

Not found, so UNCONFIRMED: any recorded memory measurement, cold-start timing, or share/keyboard-extension experiment in either repo.