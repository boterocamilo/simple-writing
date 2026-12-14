# BergamotKit

Offline translation with the Bergamot engine (Marian-NMT compiled to WASM, run in a hidden
`WKWebView`), plus on-demand downloads of Mozilla's Firefox Translations models.

The code is lifted from The Browser (`Sources/BrowserCore/Translation/Bergamot`, commit
`b86a0cd`). The engine files are byte-identical to The Browser's, and a test holds them to it.

## Products

| Product | Contents | Link from |
|---|---|---|
| `BergamotModels` | catalogue, `BergamotLanguages` (supported languages, code aliases, names; from Plain), `LanguagePackStorage`, `LanguagePackManager`, `BatchTranslationEngine`, `BergamotError`. Foundation and CryptoKit only. | anything, including the keyboard |
| `BergamotEngine` | `BergamotTranslationService`, the engine host, the scheme handler, host views, the network block. Re-exports `BergamotModels`. | apps and the share extension, never the keyboard |
| `BergamotLicenses` | the inventory as data, and `NOTICES.txt` | the app's licences screen |

`BergamotResources` (internal to the engine) holds only MPL-2.0 files: `engine.html`,
`translator-worker.js`, `bergamot-translator-worker.{js,wasm}`, `ATTRIBUTION.txt` and
`LICENSE-MPL-2.0.txt`. Keep other code out of that folder.

## Use

```swift
import BergamotEngine

let packs = LanguagePackManager(storage: .appGroup("group.app.simplewrite") ?? LanguagePackStorage())
// iOS: give the engine a view to live in, or iOS throttles it and long batches stall.
let translator = BergamotTranslationService(packManager: packs, hostView: SuperviewHostView { view.window })
let out = try await translator.translateBatch(
    paragraphs, from: Locale.Language(identifier: "da"), to: Locale.Language(identifier: "en"),
    onChunk: { partial in show(partial) }
)
```

- macOS: the default `DetachedHostView` is right. Keep the default 20 s idle teardown: a
  detached engine is demoted about 5× after ~35 s (spike S4).
- Share extension: `SuperviewHostView { [weak self] in self?.view }`, and call `shutdown()`
  when the extension leaves the screen.
- `prewarm()` boots the engine (~0.4–0.5 s) ahead of the first request.

## Changes from The Browser

1. Logging goes to `os.Logger` subsystem `app.simplewrite.bergamot` (was `AppLogger`).
2. Engine files load from `BergamotResources` (was `Bundle.module` under `Extensions/bergamot`).
3. The web view is placed by an injected `BergamotHostView`. There is no `UIApplication.shared`,
   so the package builds with `APPLICATION_EXTENSION_API_ONLY=YES`.
4. Model files are hashed while streaming from disk, off the main actor, instead of being read
   whole into memory. The URL session is injected.
5. A content rule list blocks every load from the engine page except `bergamot-asset:` (on by
   default; a test proves it against a loopback listener, with a control run).
6. Idle teardown, a WebContent-crash handler that re-boots on the next request, `prewarm()`
   and `shutdown()`.
7. Catalogue records decode field by field, so one malformed record no longer fails the whole
   list. The scheme handler serves only the engine's own files and well-formed pair keys.
8. Hardening after review (2026-12-14):
   - A shutdown during boot wins, through boot generations.
   - Boot and each round trip have timeouts (30 s and 120 s). A hung engine is torn down and
     `timedOut` is thrown.
   - Cancelling the caller stops a download once no other caller wants it, and stops a
     translation between chunks.
   - A failed download fetches the catalogue afresh.
   - Each download gets its own temporary folder, and a pair another process installed is
     never overwritten.
   - The rule list is named after its rules' hash.
   - Resource bundles are found without `Bundle.module`, so a missing bundle degrades
     instead of stopping the app.
9. NOTICES.txt covers every library compiled into the WASM, not only the four The Browser
   credited. A test scans the binary and fails on any library without a notice.

Not ported yet (backlog, from Plain): byte-level download progress, a persisted catalogue
with a TTL and a bundled snapshot fallback, and a cap of 2 resident
models (the engine page keeps 3).

## Test

```sh
swift test --package-path Packages/BergamotKit
```

The translation tests need an `ende` pair with canonical names in `$BERGAMOT_MODELS/ende` or
`~/Library/Caches/PlainTests/ende`, and are skipped otherwise. Nothing in the tests touches
the network: downloads go through a stubbed `URLProtocol`.

## Licences

The package's Swift code is MIT, like the rest of Simple. The engine is MPL-2.0, its runtime
includes Marian-NMT (MIT), intgemm (MIT) and SentencePiece (Apache-2.0), and the models are
MPL-2.0. `BergamotLicenses.notices` carries all of their texts.
