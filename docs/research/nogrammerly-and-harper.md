# Upstream study: Nogrammerly and Harper

Both clones succeeded with `git clone --depth 1`. I only read files and ran nothing from the repos.

- Nogrammerly: `/private/tmp/claude-501/s/174071570302/scratchpad/upstream/nogrammerly`, HEAD d06a071.
- Harper: `/private/tmp/claude-501/s/174071570302/scratchpad/upstream/harper`, latest commit dated 2026-12-10, crates at version 3.4.0.

Paths below are relative to those two roots. Line numbers refer to the cloned checkouts.

## TL;DR for planning

- **Nogrammerly already uses Harper, but only as a bundled `harper-ls` 3.2.0 sidecar process over LSP.** It does not link harper-core. Harper is not linked into the app at all, so the plan is to replace the sidecar with an in-process binding, not to "add" Harper.
- **The sidecar cannot work on iOS.** The iOS app and keyboard use Apple's checker plus the shared Core rules, with no Harper.
- **Nogrammerly polls the focused field every 0.5 s on the main thread.** That cannot meet a 50 ms keystroke-to-underline budget, so the AX layer needs an event-driven rewrite. The AX knowledge itself (text markers, Electron and Chromium workarounds, the Slack child-bounds fallback, the paste fallback) is the part worth keeping.
- **Harper is English-only and has a Rust API, `wasm-bindgen` bindings and a language server. It has no C ABI and no Swift or UniFFI bindings.**
  - I found no Apple integration in the repo (UNCONFIRMED for the wider ecosystem; I did no web search).
  - `harper-core` has no `no_std` markers and builds on `std` (see Harper section 6).
  - I recommend UniFFI over a thin purpose-built Rust crate.

---

# Part 1: Nogrammerly

## 1. Licence, platforms, layout

- **Licence:** MIT, "Copyright (c) 2026 Gaurabh Chakraborty" (`LICENSE:1-3`). Confirmed.
- **Platforms:** macOS 14+ and iOS 17+ in `Package.swift:6`. `iOS/README.md:6` says "Requires iOS 26" for the AI features. There is also a Windows port in `windows/` (UI Automation; `.github/workflows/windows.yml`), which is out of scope for us.
- **Swift setup:** `swift-tools-version: 5.10` (`Package.swift:1`). SwiftPM drives the Mac app. The iOS app and keyboard live in `iOS/` and use an XcodeGen `project.yml` (87 lines) that generates `Nogrammerly.xcodeproj`. `FoundationModels` is weak-linked on the Mac with `-Xlinker -weak_framework` (`Package.swift:14-16`) so the app still launches on macOS 14/15.
- **Targets:**
  - `NogrammerlyCore` is a library, shared with iOS.
  - `Nogrammerly` is the macOS executable.
  - `NogrammerlyTests` is the test target.
- **Mac target (`Sources/Nogrammerly`, 3284 lines in total across `Sources/*/*.swift`):**

| File | Lines | Role |
|---|---|---|
| `SystemWritingAssistant.swift` | 852 | AX reading, overlay, menus, fixes |
| `HarperEngine.swift` | 665 | `harper-ls` LSP sidecar client |
| `AppDelegate.swift` | 304 | App lifecycle |
| `MacWritingEngine.swift` | 264 | Harper plus Apple fallback, post-filters |
| `SetupWindowController.swift` | 211 | Setup UI |
| `HarperMapper.swift` | 199 | LSP diagnostics to `WritingSuggestion` |
| `SettingsWindowController.swift` | 195 | Settings UI |
| `RewritePanel.swift` | 158 | Rewrite preview panel |

- **Core (`Sources/NogrammerlyCore`):**

| File | Lines |
|---|---|
| `WritingEngine.swift` | 200 |
| `AIWriter.swift` | 108 |
| `Models.swift` | 64 |
| `ContextEdit.swift` | 24 |

- **iOS (`iOS/`):** `Keyboard/KeyboardViewController.swift` (276), `KeysView.swift` (219), `SuggestionBar.swift` (111), `RewritePanel.swift` (82), and `App/EditorScreen.swift` (229).
- **Tests:** `Tests/NogrammerlyTests`, including `HarperBenchmarkTests.swift` (176), `HarperFakeServerTests.swift` (250), and `Fixtures/fake-harper-ls.py` plus recorded `harper-ls-3.2.0-frames.json`.
- **CI:** `.github/workflows/swift.yml`.
  - The macOS job fetches and sha-verifies `harper-ls`, then runs `swift build` and `swift test`.
  - The iOS job builds an unsigned IPA.
  - There is no latency-regression gate (the benchmarks only report numbers).

## 2. Engine (CRITICAL)

Nogrammerly already uses Harper, as an external sidecar process.

- **Evidence:**
  - `Vendor/harper-ls/NOTICE`: "Nogrammerly bundles harper-ls 3.2.0 … redistributed unmodified from the official release asset harper-ls-aarch64-apple-darwin.tar.gz … no Harper source code is compiled into Nogrammerly itself."
  - `Vendor/harper-ls/harper-ls.pin` pins the tarball and binary sha256. The binary is 60,820,056 bytes, arm64 only; the tarball is 13.9 MB.
  - `Sources/Nogrammerly/HarperEngine.swift:3-9`: "a resident `harper-ls --stdio` sidecar driven over JSON-RPC 2.0 / LSP. Why LSP and not a linked library: Harper exposes no C ABI, and its Rust API changes between releases."
  - `script/fetch_harper_ls.sh` downloads the pinned release.
  - The binary is resolved from `HARPER_LS_PATH` or `Contents/Helpers/harper-ls` (`HarperEngine.swift:38-45`).
- **Backend selection (`HarperEngine.swift:19-28`):** `NOGRAMMERLY_ENGINE=harper|apple`, or the defaults key `NogrammerlyEngine`. If no executable is found it falls back silently to Apple, though a status line is shown.
- **Fallback and complements (Apple side):**
  - `Sources/NogrammerlyCore/WritingEngine.swift` uses `NSSpellChecker` (lines 130-180) plus local phrase and style rules.
  - It uses the user's preferred language if the checker supports it, else US English (line 179).
  - There is no `NLLanguageRecognizer` anywhere (grep over `Sources` and `iOS` found nothing), so there is no per-field language detection.
  - Apple Foundation Models do grammar proofreading (see section 5).
- **Harper config baked in (`HarperEngine.swift:96-120`):**
  - It uses `languageId = "plaintext"`.
  - It disables about 60 default-on rules that rewrite chat shorthand (Gonna, Wanna, OkToOkay, the Expand* rules, OrthographicConsistency and others).
  - It adds a chat-word list to the dictionary.
  - **These are worth reusing as a default "chat" rule profile.**
- **Chunking (`HarperEngine.swift:84-90`):** about 1000 UTF-16 units per chunk, hard limit 4000. Each chunk is sent as its own LSP document `file:///nogrammerly/focused-N.txt`, with the previous one closed. Reason given: "`publishDiagnostics` carries no version." Another stated reason: "harper-ls re-lints the whole document for every code-action request."
- **Fix retrieval:** one `textDocument/codeAction` per diagnostic (line 433). This is a latency cost in itself.
- **Post-filters (`MacWritingEngine.swift`):** `relaxSpelling` drops Harper findings for:
  - signatures and URLs;
  - words with digits;
  - capitalized words Apple's checker accepts (Harper has few proper nouns, issue #26);
  - words in the user's learned-words list.
  - These are good test cases for the new engine.

## 3. System-wide AX underlines (`SystemWritingAssistant.swift`, `@MainActor`)

- **Focus and read:**
  - The focused element comes from `AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute…)` (line ~150).
  - It skips secure text fields (`kAXSecureTextFieldSubrole`, line 161).
  - A field qualifies only if `kAXSelectedTextAttribute` or `kAXValueAttribute` is settable (line 171), which excludes Terminal scrollback.
  - It skips single-line fields inside toolbars (address bars, lines 176-177).
  - Text is read from `kAXValueAttribute`.
  - There is no `AXObserver` anywhere. Change detection is purely polling (see section 4).
- **Bounds:**
  - Standard path: `AXValueCreate(.cfRange…)` then `AXUIElementCopyParameterizedAttributeValue` with `kAXBoundsForRangeParameterizedAttribute` (lines 675-701).
  - Web areas (Apple Mail, #35): `usesTextMarkers` (line 596 onward) uses `AXStartTextMarker`, `AXEndTextMarker`, `AXTextMarkerForIndex`, `AXIndexForTextMarker`, `AXTextMarkerRangeForUnorderedTextMarkers`, `AXStringForTextMarkerRange` and `AXBoundsForTextMarkerRange`. Every converted range is read back and compared with the expected text.
  - Slack 4.53 (#25): the field answers `AXBoundsForRange` with an empty rect. The fallback walks `AXStaticText` children (paragraphs) and maps the range onto the child (lines 683-697, `childRange`).
  - A rect is rejected unless width > 0, 0 < height < 120 and it lies inside the field's visible frame (`layoutMarks`, line ~230).
- **Overlay:**
  - `UnderlineOverlay` is an `NSPanel` at `.floating` level with `canJoinAllSpaces`, `fullScreenAuxiliary`, `stationary` and `ignoresCycle` (lines 817-823).
  - It is click-through, so underlines do not take clicks.
  - A separate `FieldButtonPanel` shows the issue count (line 776).
  - Coordinates are converted from AX top-left to Cocoa with `toCocoa`.
  - Hit testing is done with a `CGEventTap` (`.cgSessionEventTap`, `.defaultTap`) on right mouse down and up (lines 252-290), which opens an `NSMenu` of fixes on right-click over an underline. The tap swallows the click.
  - "Show <app> menu" replays the right-click via `CGEvent.post(tap: .cghidEventTap)` (lines 340-341).
- **Applying a fix (`replaceText`, lines 528-548):**
  1. Verify the field text at the range still equals the expected text.
  2. Select the range (`kAXSelectedTextRangeAttribute`, or `AXSelectedTextMarkerRange` for web areas, lines 644-650).
  3. `AXUIElementSetAttributeValue(kAXSelectedTextAttribute, replacement)`.
  4. If that fails, paste.
  5. After 0.2 s, re-read; if the text and selection are unchanged (Electron reports success but does nothing), paste.
  - Paste (lines 551-570) saves the pasteboard, sets the replacement, synthesizes Cmd-V with `CGEvent` virtual key 9, and restores the pasteboard after 0.5 s.
- **Special cases:**
  - **Electron:** `AXManualAccessibility = true` on the app element (line 105).
  - **Chromium:** `AXEnhancedUserInterface = true`, matched by bundle-ID prefixes (Chrome, Chromium, Brave, Edge and others, lines 106-133), reverted on stop (lines 120-126).
  - **Terminal:** skipped on purpose.
- **Compatibility table (`docs/COMPATIBILITY.md`):**
  - Works: TextEdit, Slack 4.53, Outlook 16.115, Apple Mail, Notes, Chrome, Safari.
  - Untested: Teams, Zoom, Discord, VS Code, Sublime, Brave and other Chromium browsers.
  - Wherever underlines are missing but text is readable, the field button count and menu still work.

## 4. Threading, debounce, caching, performance

- **Main-thread polling:** `pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5…)` (line 71). Each `poll()` (lines 138-155) runs on the main actor. It reads the focused element and value, compares UTF-16, and on change calls `MacWritingEngine.analyze(value)` synchronously, then `layoutMarks()` every poll. Worst-case underline latency is therefore roughly 500 ms plus the lint time.
- **Main thread waits for Harper:** `MacWritingEngine.mainThreadBudget = 0.15 s` (line 13).
  - A lint calls `harper.lintPass(text, deadline:, waitForLock: false)`, which blocks on a `DispatchSemaphore.wait(timeout:)` (`HarperEngine.swift:422, 568`).
  - On a miss it shows Apple-checker results and runs `catchUp(text)` on a background queue.
  - It also uses `usleep(10_000)` and `usleep(1_000)` busy-wait loops (`HarperEngine.swift:291, 294, 342`).
  - It documents its own lock-ordering hazard (a comment at lines 56-57).
- **LLM debounce:** `scheduleProofread` waits `Task.sleep(900 ms)`, then runs `AIWriter.proofread` and merges the result only if `self.text == value` (lines 214-225). This is the only real debounce.
- **Caches:**
  - Harper chunk cache keyed by the chunk's UTF-16 array, LRU-ish at 512 entries (`HarperEngine.swift:194-195, 449-451`).
  - AI paragraph cache, cleared wholesale above 500 entries (`AIWriter.swift:11, 49`).
  - `markerFieldCache` for web areas.
- **Own numbers (what the benchmark test reports, not published results):**
  - `HarperBenchmarkTests.swift` reports `cold_start`, `keystroke_lint_p50/p95_ms`, `unchanged_p50_ms` and `analyze_harper_*`.
  - The `MacWritingEngine` comment says a warm keystroke takes "about 14 ms".
  - **UNCONFIRMED:** no result file is checked in, and I did not run the benchmark.
  - There is no CI threshold: nothing fails the build on regression.

## 5. Apple Intelligence (`AIWriter.swift`, `@MainActor` enum)

- **Availability:** `if #available(macOS 26, iOS 26, *) { SystemLanguageModel.default.isAvailable }` (lines 13-15). Every entry point returns `[]` or `nil` when unavailable.
- **Prewarm:** `LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations)).prewarm()` (line 20).
- **Proofread (lines 24-52, 69-92):**
  - Paragraph by paragraph (skips paragraphs over 2500 chars or without letters), with the cache above.
  - Prompt: "You are a meticulous proofreader. Report every grammar, spelling… 'original' must be copied verbatim… Never report text that is already correct."
  - It uses a `DynamicGenerationSchema` (an `Issue` array of up to 20, with original, replacement, kind and explanation) and `GenerationOptions(sampling: .greedy)`.
  - It maps `original` back to a range, using `WritingEngine.wordRanges` first and falling back to the exact substring, and skips overlapping ranges.
- **Rewrite (lines 54-62):** instruction "Rewrite the user's text so it reads \(tone.instruction). Fix any grammar, spelling and punctuation mistakes. Keep the original meaning, language, names, numbers, links and line breaks. Reply with only the rewritten text." Tones come from `WritingTone`. If AI is unavailable it falls back to `WritingEngine.rewrite` (local rules), as in `iOS/Keyboard/KeyboardViewController.swift:251`.
- **Language handling:** none. The schema and prompts are English-oriented; the rewrite prompt only says "keep the original language". There is no use of `SystemLanguageModel.supportedLanguages` (UNCONFIRMED; a grep for `supportedLanguages` was not run, but no language logic appeared in the files I read).
- **iOS keyboard (`KeyboardViewController.swift:70, 180-187, 235-251`):** it runs `AIWriter.prewarm()`, `WritingEngine.analyze` (Apple spell plus rules), `AIWriter.proofread` and `AIWriter.rewrite` inside the keyboard extension. The doc comments mention neither the extension memory limit nor Harper.

## 6. Quality issues not to inherit

- 0.5 s main-thread `Timer` polling (`SystemWritingAssistant.swift:71`, `permissionTimer` at 59). `layoutMarks` re-queries AX bounds for every mark on every poll, with no `AXObserver`.
- Synchronous AX calls and Harper waits on the main actor (up to 150 ms blocking, or 1 s without a budget); `usleep` spin loops and semaphore blocking (`HarperEngine.swift`); `@unchecked Sendable` on the engine.
- The LSP sidecar approach:
  - a 60 MB arm64-only binary;
  - one `codeAction` round trip per diagnostic;
  - chunk-as-document-URI hacks;
  - it cannot ship in an iOS app;
  - process spawn and restart logic.
- `AIWriter` is `@MainActor`, and its static caches are unsynchronized static state.
- Force casts and `try!`: 12 hits of `try!` or `as!` across `Sources` and `iOS`. For example `AXUIElement` casts after a `CFGetTypeID` check (`SystemWritingAssistant.swift:~152, 658-659`) are guarded, and `try! GenerationSchema` (`AIWriter.swift:103`) is commented as safe.
- Fixed `asyncAfter` delays (0.2 s and 0.5 s) in the fix and paste paths, and a global pasteboard rewrite with simulated Cmd-V, which is racy and clobbers the clipboard if the restore is missed.
- `CGEventTap` with `.defaultTap` that swallows right-clicks, which needs the Input Monitoring permission and can be disabled by the system (`tapDisabledByTimeout` is handled at line ~274).
- `AXEnhancedUserInterface` is set on Chromium browsers (known to cause side effects such as animation changes, though that is my general knowledge, not from the repo). It is reverted on stop (lines 120-126).
- No language detection. A fixed 900 ms debounce for the LLM only. Benchmarks without regression gates. Only one SwiftPM package for Core; Harper logic lives in the Mac target, so Core cannot use it on iOS.

---

# Part 2: Harper

## 1. Licence, crates, API

- **Licence:** `LICENSE` is Apache License 2.0, and `harper-core/Cargo.toml` and `harper-ls/Cargo.toml` say `license = "Apache-2.0"`. Confirmed. There is no NOTICE file (Nogrammerly's NOTICE says the same).
- **Workspace (`Cargo.toml:1-3`):** `harper-cli`, `harper-core`, `harper-context-ranker`, `harper-ls`, `harper-comments`, `harper-wasm`, `harper-tree-sitter`, `harper-html`, `harper-literate-haskell`, `harper-typst`, `harper-stats`, `harper-pos-utils`, `harper-brill`, `harper-ink`, `harper-python`, `harper-jjdescription`, `harper-thesaurus`, `harper-asciidoc`, `harper-tex`, `harper-git-commit`, `fuzz`. `harper-desktop` is Tauri and excluded from the workspace. `packages/` holds harper.js, the VS Code, Chrome, Obsidian and WordPress plugins and `lint-framework`.
- **`harper-core` 3.4.0**, edition 2024, stable toolchain (`rust-toolchain.toml`). `harper-core/src` holds `document.rs`, `linting/` (388 files), `spell/`, `parsers/`, `expr/`, `weir/` and `language_detection.rs`.
- **Public API (`harper-core/src/lib.rs`, `README.md`):**
  - `Document::new_curated(text, &PlainEnglish)` (`document.rs:62`) and `Document::new(text, parser, dictionary)` (line 54).
  - `FstDictionary::curated()`, which returns an `Arc` to a global `LazyLock` (`spell/fst_dictionary.rs:28-29`).
  - `LintGroup::new_curated(dict: Arc<impl Dictionary>, dialect: Dialect)` (`linting/lint_group/mod.rs:608`), with `with_lint_config` (603) and `set_all_rules_to` (555).
  - `Linter::lint(&mut self, &Document) -> Vec<Lint>` (`linting/mod.rs:422-425`).
  - `Lint { span: Span<char>, lint_kind: LintKind, suggestions: Vec<Suggestion>, message: String, priority: u8 }` (`linting/lint.rs:11-28`).
  - `Span<char>` is a **char (Unicode scalar) index into the document's `Vec<char>`**, not UTF-16 or UTF-8, so a Swift binding must convert offsets to UTF-16 (NSRange).
  - `IgnoredLints`, `LintContext` and `Lint::spanless_hash` ("not stable across Harper versions", `lint.rs:31-36`) support ignore-lists.
- **Curated English linter, from the example in `harper-core/README.md`:**

  ```rust
  let document = Document::new_curated(text, &PlainEnglish);
  let mut linter = LintGroup::new_curated(FstDictionary::curated(), Dialect::American);
  let lints = linter.lint(&document);
  ```

- **Dialects:** `Dialect` enum with `American`, `Canadian`, `Australian`, `British`, `Indian` (`dict_word_metadata.rs:1126-1132`), plus a "guess dialect used in the document" helper (line ~1134).
- **Other:** `linting::LintGroup::all_descriptions` lists rule names for a settings UI. `harper-core/src/weir` and `weirpack` are a rule DSL and pack format (`docs/weir.md`). I did not read these further.

## 2. Languages

- English only: `README.md:34` says "Harper currently only supports English, but the core is extensible to support other languages, so we welcome contributions."
- The only non-English-adjacent code is `language_detection.rs` (`is_doc_likely_english`, a dictionary-based English check), which could gate Harper, but it is not a language identifier.
- I found no non-English work in the tree. UNCONFIRMED beyond a directory and README skim.

## 3. Existing bindings

- **`harper-ls`** (LSP over stdio, uses `tower-lsp-server` and tokio; `harper-ls/Cargo.toml`). It is what Nogrammerly uses.
- **`harper-wasm`** (`crate-type = ["cdylib","rlib"]`, `wasm-bindgen 0.2.97`, `serde-wasm-bindgen`) feeds the npm package `packages/harper.js`.
- **No C ABI, UniFFI, swift-bridge or Swift sources.** The only Swift file in the repo is a syntax fixture, `packages/vscode-plugin/src/tests/fixtures/languages/swift.swift`. A grep for ios, aarch64-apple and uniffi in tomls and ymls found nothing relevant.
- **UNCONFIRMED:** whether any third-party Swift or iOS binding exists on crates.io or GitHub. I did not search the web.

## 4. Performance

- **Claims (`README.md:23-30`):**
  - "it takes milliseconds to lint a document";
  - less than 1/50th of LanguageTool's memory footprint;
  - small enough for WebAssembly;
  - LanguageTool needs about 16 GB of n-gram data.
  - No published numbers in the README.
- **Benchmarks:** criterion benches in `harper-core/benches/`: `parse_essay.rs` (benches `parse_essay`, `lint_essay` with a reused `LintGroup`, and `lint_essay_uncached` which rebuilds dictionary and linter each iteration) and `spellcheck.rs`, over `essay.md` and `misspelled_words`. `harper-wasm/src/bench.rs` exists. I did not run them, so no numbers.
- **Not incremental at the Document level.** A `Document` is parsed from the whole text and `Linter::lint` takes the whole `Document`. Partial caching exists inside `LintGroup`:
  - `chunk_expr_cache` and `sentence_expr_cache` are `LruCache<(u64,u64), BTreeMap<String, Vec<Lint>>>` of 1000 entries, keyed by a hash of the chunk or sentence plus the config hash (`lint_group/mod.rs:406-413, 427-428`).
  - Only the expression-based linters (`ExprLinter` for `Chunk` and `Sentence`) benefit. Non-expr `Linter`s rerun over the whole document.
  - So a keystroke re-parses the document (cheap) and reuses cached expr results for untouched chunks.
  - A cache-reuse correctness issue is possible across a reused `LintGroup` if the config changes. The config is part of the key, per the comment.
- **Dictionary:** embedded and compiled into the binary.
  - `CURATED_DICT_STR = include_str!("../../dictionary.dict")` (`spell/dictionary.rs:8`), about 795 KB source, plus `annotations.json` of about 17 KB.
  - `FstDictionary::curated()` builds lazily on first call through `LazyLock` (`fst_dictionary.rs:28-29`), so first-use cost is paid at startup unless prewarmed. **I did not measure it (UNCONFIRMED).**
  - `harper-brill` embeds a POS tagger and chunker: `trained_tagger_model.json` (660 KB), `trained_chunker_model.json` (53 KB), `finished_chunker/vocab.json` (628 KB) and `model.mpk` (806 KB) via `include_bytes!` (`harper-brill/src/lib.rs:39-40`). The `harper-brill` Cargo.toml includes `burn` (a grep for 'burn' in it printed nothing visible, so UNCONFIRMED; the constants are named `BURN_CHUNKER_*`).
  - The `thesaurus` and `context-ranking` features are default-on (`harper-core/Cargo.toml` `[features] default`) and add embedded data. `concurrent` brings `boxcar`.
- **Memory and binary size:** not documented in the repo. Datapoint from Nogrammerly: `harper-ls` 3.2.0 release binary is 60.8 MB (arm64, `Vendor/harper-ls/harper-ls.pin`), but that includes tokio, all the parsers and tree-sitter; a purpose-built static lib will be smaller. Release profile is `lto = "fat"`, `panic = "abort"`, `opt-level = 3` (`Cargo.toml`).

## 5. Thread safety

- `Linter: LSend` where `LSend = Send + Sync` when the `concurrent` feature is on (`sync.rs:7-16`; without it `LSend` is empty and `Lrc` presumably becomes `Rc`, UNCONFIRMED). With default features (`concurrent` on) linters are `Send + Sync`, and the dictionary is an `Arc`.
- `lint` takes `&mut self` "for caching purposes" (`linting/mod.rs:424`), so a `LintGroup` is reusable across calls but needs exclusive access: wrap it in a `Mutex` or give it one actor/queue, or use one group per worker (the dictionary can be shared).
- Reuse is the intended pattern: the `lint_essay` bench reuses the group, and the cache lives inside it.

## 6. Binding recommendation for Swift

- **Recommend UniFFI (Rust-proc-macro style) over a small new `harper-swift` crate** (our own, not part of upstream) that exposes a narrow API: `Checker(dialect, disabledRules, extraWords)`, `lint(text) -> [Finding{startUtf16, endUtf16, kind, message, suggestions, ruleName?}]`, `ignore`, `addWord`, `listRules`. Reasons:
  - It generates idiomatic Swift (async-safe, objects, enums, records).
  - UniFFI is Mozilla-maintained, the same org as Bergamot. Note that I did not verify its iOS feature coverage; that is my general knowledge, not from the repo.
  - Do the char-to-UTF-16 conversion in Rust at the boundary (Harper spans are `char` indices, see section 1).
- **Alternatives:** swift-bridge (less overhead, but a smaller community) or cbindgen plus a hand-written Swift wrapper (the most control, and the most boilerplate and unsafe code). I would not choose either unless UniFFI blocks.
- **Packaging:** build a static lib for `aarch64-apple-darwin`, `x86_64-apple-darwin`, `aarch64-apple-ios` and `aarch64-apple-ios-sim` (the last two are rustup tier-2 targets; also `x86_64-apple-ios` if Intel simulators matter), combine the macOS ones with `lipo`, and ship an XCFramework through a SwiftPM binary target. Pin the Harper version and run the benchmark in CI.
- **iOS and dependency risks:**
  - I found no `no_std` markers in `harper-core/src/lib.rs`. Nothing in the files I read blocked iOS targets, but I **did not build for iOS (UNCONFIRMED)**.
  - Dependencies are mostly pure Rust (`fst`, `hashbrown`, `lru`, `regex`, `pulldown-cmark`, `serde`, `zip` with only `deflate`, `ammonia`, `trie-rs`). `ammonia` and `zip` are the most likely to be heavy or avoidable. A first iOS build in an empty crate will confirm it.
  - Disable the default features `thesaurus` and `context-ranking` to cut size; this will reduce rule quality, so measure.
  - `harper-ls` and its tokio, tower-lsp and `open` dependencies must not go into the binding crate.
  - The keyboard extension memory budget: UNCONFIRMED. We need a measured resident-size number for dictionary plus models. Fall back to the plan of running the keyboard with Harper's spell and lightweight rules only, if the full linter is too big.

## 7. Release pace and API stability

- Version is 3.4.0 (`harper-core/Cargo.toml`) and the latest commit is dated 2026-12-10. Nogrammerly pins 3.2.0, so there are at least two minor releases in a short window. I did not inspect tags or the changelog, so cadence is UNCONFIRMED.
- API stability risk:
  - **Rule names and `spanless_hash` are explicitly unstable** ("Do not assume that these hash values are stable across Harper versions", `lint.rs`). Nogrammerly's 60-rule disable list was "generated from `harper-cli config`" for 3.2.0 and will drift.
  - The Nogrammerly author chose LSP because "its Rust API changes between releases" (`HarperEngine.swift:6`), so expect the Rust API to change between versions.
  - With our own thin Rust crate, upstream churn is isolated to one file. Pin the version in `Cargo.lock` and add a golden test corpus.
  - Licence note for our NOTICE files: Apache-2.0 section 4 needs attribution (Nogrammerly's NOTICE shows the pattern), and MIT for Nogrammerly code that we reuse.
