# Simple: architecture and phased plan

Renamed from the code name Idiomatic on 2026-12-13; bundle IDs app.simplewrite.*

Simple is an open-source writing assistant for macOS and iOS that runs fully on the device. It needs no account and sends no telemetry. This file is the plan, written before any code. The evidence behind it is in [`research/`](research/), and [`research/verification.md`](research/verification.md) lists the claims that were re-checked.

## Starting point

- **Nogrammerly (MIT) already uses Harper**, but only as a 60 MB arm64 `harper-ls` sidecar process over LSP. That cannot run on iOS, and it costs one round trip per finding. Its AX layer polls every 0.5 s on the main thread. So we keep its shell and its AX knowledge, and replace the engine link and the event loop:
  - **Kept:** web-area text markers, the Slack bounds fallback, the Electron/Chromium flags, the click-through overlay panel, fix-then-verify, the chat rule profile, the `relaxSpelling` filters, the `AIWriter` prompts, and the keyboard UI.
- **Harper (Apache-2.0)**: we link `harper-core` in-process through our own thin Rust crate, `harper-bridge`. It converts Harper's `char` spans to UTF-16 at the boundary. Two hand-written C bridges already exist (harper-swift, eGlu). Neither is maintained against 3.4.0, and neither is confirmed on iOS.
- **Bergamot** (decided 2026-12-13: it stays the translation engine). Apple's Translation framework was considered and set aside, because it covers about 21–30 languages against Bergamot's ~55 and shows a system download sheet. The Browser's copy is canonical. It is WASM in a Worker inside a hidden `WKWebView`, about 6 Swift files with a logger as the only outside dependency. We extract it and do not rewrite it.

## Architecture

```
rust/harper-bridge        → HarperBridge.xcframework (macOS arm64/x86_64, iOS, iOS-sim)
Packages/SimpleCore    HarperKit · CheckCore (scheduler, LanguageRouter, findings, dictionary) · SystemSpelling · AIWriter
Packages/BergamotKit      BergamotModels (no WebKit, extension-safe) · BergamotEngine · BergamotResources (MPL-2.0 only) · BergamotLicenses
Packages/SimpleUI      tokens + components; SimpleUICore = extension-safe subset (no TideKit)
Apps/macOS                menu bar app: AXWatcher · GeometryResolver · UnderlineOverlay · FixApplier · popovers
Apps/iOS                  app · Keyboard extension · Share extension
```

**Typing path.** Everything below runs off the main thread, and nothing is loaded on this path.

1. **Change event.**
   - Mac: an `AXObserver` for value, selection and focus changes, on a dedicated AX thread.
   - iOS app: its own text view.
   - Keyboard: `UITextDocumentProxy`.
2. **Incremental diff.** Only the dirty paragraph is re-checked. Other findings and their cached geometry shift by the edit delta.
3. **Language routing.** `NLLanguageRecognizer` runs per field with the user's languages as hints and hysteresis. It switches per paragraph or sentence only on high confidence, with thresholds set from measurements.
4. **Instant tier.** Latest-wins coalescing plus a short trailing debounce, 0–30 ms, tuned in S1.
   - English: Harper, filtered by the system speller for proper nouns.
   - Other languages: the system speller.
   - Neither: a "not checked" chip.
5. **Deferred tier.** An 800 ms debounce, cached per paragraph. Foundation Models proofreads, but only where `supportsLocale` is true at run time, and its corrections are matched back to the text locally. It is optional for English, on top of Harper. Languages Apple doesn't report get spelling only.
6. **Render and apply.**
   - Mac: `CALayer` underlines in a click-through panel. Clicks come from a listen-only global mouse monitor, a hotkey and the field badge, not a swallowing event tap (the permission is checked in S5). Fixes use AX set-and-verify, falling back to paste.
   - Keyboard: the suggestion bar, and fixes go through the proxy.

**Lazy loading.**

| What | When it loads |
|---|---|
| Harper dictionary and linter | In the background at launch |
| Foundation Models session | Prewarmed when a field in a supported language takes focus |
| Bergamot web view | Created on the first translation, torn down after 45 s idle |

**Rewrites and translation.**
- **Tone rewrites** use `AIWriter`, streamed. The 4K context means chunking by paragraph. The local rule fallback is English-only.
- **Translation** uses BergamotKit. It covers Mozilla's catalogue, pivoting through English, and cannot translate into CJK yet. Models download on demand into the App Group, are hashed while streaming, and have a bundled catalogue snapshot as a fallback, because Remote Settings has no stability guarantee.

| Target | Runs | Never |
|---|---|---|
| Mac app, iOS app | everything | — |
| Share extension | translation (detached web view host), checking, rewrite if S3 allows it, otherwise hand off to the app | TideKit |
| Keyboard | Two modes, like LanguageTool's keyboard. **Typing:** Harper (a trimmed build if S2 requires it) and `UITextChecker` on the text around the caret; top fixes in the bar, underlines in the keyboard's own preview strip. **Review:** reads the whole message through `UITextDocumentProxy` (moving the caret with `adjustTextPosition` to collect text past the context window), swaps the keys for one card per issue, and moves the caret to each issue so the app's own selection shows it. Router per message. | WebKit, Foundation Models (until S3), TideKit, network, Full Access (checking is on-device, so unlike LanguageTool it needs none) |

**Privacy.**
- `BergamotModels` is the only network code. CI checks this with a grep and a `URLProtocol` test.
- The engine web view gets a `WKContentRuleList` that blocks everything except `bergamot-asset:`, with a test that asserts it.
- `PRIVACY.md` says that model downloads reveal your IP address and language pair to Mozilla's CDN.
- The keyboard keeps learned and ignored words in its own store. The app merges them into the shared dictionary when it opens, because a keyboard without Full Access cannot write to the App Group.
- The Mac app skips secure fields and pauses during Secure Input.

**UI.**
- Tero Overlay's rules become this repo's `CLAUDE.md` plus `scripts/lint.sh`. The iOS addendum adds 44 pt targets, Dynamic Type, no `UIApplication.shared` in extensions, no Metal or continuous animation in the keyboard, and glass behind `#available(…26…)` with a material fallback.
- TideKit is used in the apps only, mainly:
  - `TideRedlineCompare`: before/after for rewrites and translations.
  - `TideInkStream`: streamed rewrites.
  - `TideSlidingSegmentControl`: the tone picker.
  - `TideToastDeck`: Applied / Undo / Model ready.
- Further fits are listed in the research notes.
- **Visual language (decided 2026-12-13):** plain geometric shapes with no characters or faces, shown on the mockup canvas page "Shapes (v4)". Each job has a shape and a system colour: a red circle for spelling, a blue square for grammar, a green triangle for style, yellow overlapping circles for translation and a teal half-disc for privacy. Deep orange (#C93400) is the app accent, and there is no purple. Buttons take their job's colour. Flat fills with no shadow edges or stripe borders. The app mark is a circle, a square and a triangle. The shapes are SwiftUI `Shape`s with no image files and no SF Symbols as brand marks.

**Licences.** `THIRD_PARTY_NOTICES.md` is generated:
- MIT: Nogrammerly, plus any bridge prior art we reuse.
- Apache-2.0: Harper, SentencePiece.
- MPL-2.0: Bergamot, its models, and UniFFI if S1 picks it, each with a source pointer.
- Every Rust crate grouped by its own licence, via `cargo about`.

CI fails on a licence that isn't listed. We port The Browser's `LicenseNoticesTests`.

## How each goal is measured

**Gating model.**
- **Per PR, hosted CI.** Base and head are benchmarked in the same job and interleaved. The build fails if the ratio of medians regresses by more than 10%. CPU-instruction counts (criterion, `XCTCPUMetric`) are used where wall time is too noisy. There are no absolute millisecond gates on shared VMs.
- **Merge queue and maintainer branches only, self-hosted Apple silicon.** These run the end-to-end AX tests that need a TCC grant. They never run on fork PRs.
- **Release gates, on device.** Keyboard and iPhone numbers.
- **Provisional budgets.** All budgets are provisional until the spikes measure them. The results go in `docs/benchmarks/`.

| Goal | Metric | Target | Gate |
|---|---|---|---|
| **1. Fast** | Keystroke that completes a word → underline **presented on screen**. The end is the display-link presentation time, not the `CATransaction` commit. Budget: AX read ≤ 10 + engine ≤ 15 + geometry ≤ 8 + one frame ≤ 17. | ≤ 50 ms p95 in native-AX hosts (NSTextView, WebKit). Chromium and Electron are reported only. | self-hosted |
| | Harper lint of one dirty paragraph; one scheduler pass in a 10k-char document; allocations and instructions per keystroke | set by S1, then ratio-gated | per PR |
| | Keyboard: key tap → bar updated, cold start, peak memory. Measured with signposts inside the extension, a host test app, Instruments and `os_proc_available_memory()`. | ≤ 50 ms; memory ≤ the S2 ceiling − 30% | release |
| **2. Any language** | Router accuracy on a labelled corpus of short, sentence, paragraph and mixed texts, with a confusable-pairs list (es/pt, da/nb/sv). No language flip within one word. | threshold set from the first run | per PR (pure, mocked capabilities) |
| | Engine matrix: every language the OS reports maps to the right tier | no unexpected diff | self-hosted / device (machine-dependent) |
| | English golden corpus: precision and recall, and false positives on chat text | no regression from baseline | per PR |
| | Foundation Models seeded-error corpus per reported language: recall, and findings that don't map back to the text | 0 unmapped | device (needs Apple Intelligence hardware) |
| | Translation: round-trip smoke per pair from cached models | pass | self-hosted |
| **3. UI rules + TideKit** | `lint.sh`: hard rules plus budgets that may only fall | 0 new hits | per PR |
| | Snapshots in light, dark, largest Dynamic Type and Reduce Motion; `performAccessibilityAudit()` | pass | per PR |
| | Each screen's PR names the TideKit effect it uses, or why none fits | review | PR template |

## Phases

**0. Spikes (about 1 week, throwaway code).** These set every budget above.

| Spike | Question |
|---|---|
| S1 | Does `harper-core` 3.4.0 build for iOS and macOS? UniFFI or a C header? Latency, size and RSS with and without `thesaurus` / `context-ranking`. |
| S2 | What is the keyboard memory ceiling on the oldest supported iPhone, and what does Harper cost resident there? |
| S3 | Do Foundation Models work in the keyboard and share extensions? |
| S4 | Bergamot in a share extension and the menu bar app: RSS, cold/warm timing, detached web view throttling. |
| S5 | `AXObserver` and bounds coverage across the compatibility list; the click route without Input Monitoring; whether the Mac App Store is possible. |
| S6 | `NSSpellChecker` off the main thread under Thread Sanitizer; `UITextChecker` cost. |
| S7 | Keyboard whole-message reading: how much text `documentContextBefore/AfterInput` returns per app, whether walking the caret with `adjustTextPosition` recovers the full message reliably and fast enough (Messages, Mail, Notes, WhatsApp, Slack, Safari fields), and whether the caret jumps are visible or disruptive. |

**Phase 1. Foundations.**
- Fork Nogrammerly from `d06a071` to keep provenance, then restructure it into the layout above.
- Add `CLAUDE.md` and `lint.sh`.
- Set up CI: build, tests, lint, notices, the no-network guard, and A/B benchmarks.
- **Exit:** the wired skeleton passes CI.

*Progress (2026-12-14).* CI exists.
- **`scripts/ci.sh`** runs the stages locally: lint, guards, harper, test, mac, ios, bench.
- **`.github/workflows/ci.yml`** runs the same stages. It replaces Nogrammerly's `swift.yml`. It is unverified on GitHub, because the repository has no remote of its own yet.
- **`scripts/guards.sh`** is the no-network guard:
  - networking APIs only in `LanguagePackManager` (plus the session parameter in `SimpleTranslator`);
  - web addresses only for the model catalogue and licence pages;
  - only the engine loads a web page;
  - the keyboard requests no Full Access.

  It also checks the licences:
  - the notice files exist and name every shipped component;
  - remote Swift packages must be in `THIRD_PARTY_NOTICES.md`;
  - every Rust crate built for the four Apple targets (221) has an allowed SPDX licence, with OR/AND parsed properly.
- **Benchmarks.**
  - Done: the keystroke benchmark is reported, and only the median is gated.
  - Still to do: the A/B ratio benchmarks against the base branch.

**Phase 2. Core.**
- `harper-bridge` and HarperKit, the scheduler, the router, SystemSpelling, `AIWriter` (off the main actor, language-gated), and the corpora.
- **Exit:** the engine and router gates pass.

**Phase 3. macOS menu bar app.**
- AXWatcher, GeometryResolver, the overlay, FixApplier, the popovers, per-app enable, settings, and notarization.
- **Exit:** the 50 ms end-to-end target is met on the self-hosted runner, and the compatibility table is filled in.

*Progress (2026-12-13).*
- **Harper in process.** The Mac app links harper-core 3.4 through HarperKit (`LocalHarper`), so there is no harper-ls process or pipe. It keeps the sidecar's contract: chunk cache, deadlines, catch-up, and "(Harper)" titles. The sidecar stays only as the fallback for builds without the xcframework.
- **Speed.** A full `MacWritingEngine.analyze` after a keystroke in a 1,000-character field is p50 11–12 ms and p95 ~12.5 ms (M3, debug build, `LocalHarperTests.keystrokeLatency`).
- **Change-driven checking.** An `AXObserver` on the frontmost app checks on the next run-loop pass after a value, focus or window change. Checks are capped at one per 16 ms, with a 0.5 s AX messaging timeout. The 0.5 s poll remains as a safety net, and also handles scrolling.
- **Latency readout.** The status menu shows change → underline latency (median and p95) for checks that read new text.
- **Not done yet.**
  - AX work still runs on the main thread, not a dedicated AX thread.
  - The end-to-end figure stops at the overlay update, not the display frame.
  - It has not been measured in real apps (needs the user's Accessibility grant).

*Language on the Mac (2026-12-14).* The Mac app checked every text with Harper, which is English only, so a Spanish message would get English guesses throughout, as the iOS audit showed. Now:
- **Detection per field.** Each Everywhere field, and the editor, has its own `MacLanguage` (`LanguageHysteresis`), reset only when a different field gains focus.
- **Routing.** English goes through Harper as before. Other languages use `NSSpellChecker` in that language, through an orthography option that leaves the shared checker alone, with the English phrase rules off. Apple Intelligence is told the language.
- **Fallback.** With nothing detectable the fallback is English, not the first system language.
- **Choosing.** The field menu has "Language: Spanish ▸" and the editor a language pull-down. Both offer only languages this Mac can check, say "(chosen)" and "(can't check)", and have Detect Automatically.
- **Review.** 2 Sonnet reviewers, each checked by a second agent, made 6 findings, all fixed. One more was refuted.

**Phase 4. BergamotKit extraction.** This can run alongside Phase 3.
- Lift the files and add only the seams that extensions need:
  - a logger,
  - `Bundle.module`,
  - a host-view seam that replaces `UIApplication.shared`,
  - streaming hashing,
  - the network-blocking rule list.
- Plain's improvements (idle teardown, TTL cache, byte progress, alias map) go to a backlog, except the idle teardown, which extensions need.
- **Exit:** the ported smoke and licence tests pass.
- The Browser can adopt the package later. Plain (JS only) syncs the engine files and licences from `BergamotResources` instead.

*Progress (2026-12-14).* `Packages/BergamotKit` exists, with the products `BergamotModels` (no WebKit), `BergamotEngine` and `BergamotLicenses`. The MPL-2.0 files sit alone in `BergamotResources`.
- **Seams in.** Logger, resource bundle, an injected host view (no `UIApplication.shared`), hashing while streaming, the network-blocking rule list, idle teardown (20 s default), and a WebContent-crash handler.
- **Tests.** 23 pass (`swift test --package-path Packages/BergamotKit`):
  - The real engine translates en→de under macOS WebKit: ~0.5–0.8 s cold for 2 sentences, and 50 sentences in 3 chunks.
  - The rule list stops a loopback connection that the control run makes.
  - Downloads are checked against a stubbed CDN: tampered file, HTTP error, unsupported pair, shared download.
  - The ported licence tests, and a SHA-256 check that the engine files are unchanged.
- **Extension-safe.** The package compiles for iOS with `APPLICATION_EXTENSION_API_ONLY=YES`, and lint keeps `UIApplication.shared` out of packages and WebKit out of `BergamotModels`.
- **Fixed on the way.** One malformed catalogue record no longer fails the whole list. The Browser has the same bug.
- **Backlog (from Plain).**
  - Byte-level progress.
  - A persisted catalogue with a TTL, plus a bundled snapshot.
  - Two resident models instead of three.
  - Recycling the web view every ~25 s of continuous work on macOS.
- **Not done.**
  - No app links it yet (Phase 5).
  - Not run on a device or in a share extension.
  - The Browser and Plain have not adopted it.

**Phase 5. Translation in the Mac app, then the iOS app and share extension.**
- The editor, the model manager, rewrite, and translate.
- **Exit:** snapshot and accessibility audits pass, and translation works offline after a download.

*Progress (2026-12-14), Mac.* Translation is in the Mac app, offline once a pair is downloaded.
- **Where.** Right-click a selection → Translate…; the field menu → Translate selection… / Translate entire text…; the main window's Translate button. Every result is a preview with Replace / Copy / Close, and Replace refuses if the text changed meanwhile.
- **Consent.** Simple detects the language (NLLanguageRecognizer, mapped onto the catalogue's codes). It asks before downloading a missing pair, which is the only network use in Simple (docs/PRIVACY.md). Then it translates line by line with `TranslationLayout`, so lists, indents and blank lines survive, and lines appear as they arrive.
- **Settings.** "Translate into", the downloaded pairs with their sizes, removing a pair, and Simple > Open-Source Licences (Simple, Harper, and BergamotKit's notices in full).
- **Bundle.** `script/build_and_run.sh` copies BergamotKit's two resource bundles into `Contents/Resources` and fails without them.
- **Tests.** 17 cover the flow:
  - layout round-trips and language detection;
  - the card asks before downloading, and nothing is written before the user agrees;
  - every control is labelled;
  - an installed en→de pair translates through the card, and Replace returns German.
- **Not done.**
  - The iOS app and share extension (Phase 5b).
  - Not tried by hand in real apps (needs the Accessibility grant).
  - Snapshot tests.
  - Recycling the engine during translations longer than ~30 s.
- **Review (3 Sonnet reviewers, each checked by a second agent).** 11 findings confirmed, 4 plausible, none refuted. All were fixed except one: in other apps the card can't be driven from the keyboard, because it never takes focus. VoiceOver reaches its controls, and Escape closes it.
  - The biggest fix: the WASM contains 15 libraries that The Browser never credited, including yaml-cpp, PCRE2, protobuf-lite and CLI11. Their licence texts are now in NOTICES.txt, fetched at the pinned commits, and a test guards it.

*Progress (2026-12-14), iOS.* Translation is in the iOS app and a share extension.
- **Shared code.** The logic moved into the `SimpleTranslate` library: `SimpleTranslator` plus `TranslationFlow`. `TranslationFlow` is one set of steps: choose language → consent → download → translate → result. The Mac card, the iOS sheet and the share extension only draw it, so the consent wording and the rules are identical everywhere.
- **App.** The editor's Translate button opens a sheet for the whole document. It shows the language pickers and the translation as it arrives, then offers Replace (refused if the text changed) or Copy. Its Languages screen lists, sizes and removes downloaded pairs and links to the full licence notices. The engine view lives in the key window, and the engine shuts down on a memory warning.
- **Share extension.** "Simple" appears in the share sheet for any text. It hosts the engine in its own view, offers Copy, and shuts the engine down when it closes.
- **Keyboard.** It links no translation code (checked in the built binary), and lint forbids it.
- **App Group.** Its entitlement is ready but commented out, because Xcode has no Apple account signed in and the wildcard profile can't carry it. Until then the share extension downloads its own models.
- **Review (2 Sonnet reviewers, each checked by a second agent).** All 10 findings are fixed:
  - a teardown fails requests still waiting on the engine;
  - the share extension stops its work when it closes;
  - downloaded languages can't be removed mid-use;
  - VoiceOver hears when the step changes;
  - 44 pt pickers;
  - the language lists are sorted once;
  - honest download wording.
- **Not done.**
  - Not tried on the phone yet.
  - No measurement of the share extension's memory with the engine running (the WebContent process is separate).
  - No translation of a selection in the iOS editor (whole document only).

*Language detection (2026-12-14, from a device report).* "Hoola que mas mi querisa" was checked as English. Three causes:
- The S6 rules locked a language from the first letters, and a message under 25 characters never switched.
- Typos made the detector read Catalan.
- Halfway through a word, its guess swings.

The fix (`LanguageHysteresis`):
- Nothing is committed under 8 characters, and two agreeing checks switch the language.
- Only whole words are read.
- The recognizer's guesses are re-weighted: the user's languages ×4 (system languages and their added keyboards), widely used languages ×2. NL hints are not used, because they act as a filter (hinting English turned Danish and French into English).
- The reviewer's language label is a menu, so the user can choose the language for the message.

Still wrong without a user language: "Salut, ça va ?" (Catalan) and "Hej med dig, ses vi" (Swedish). For those the label menu is the fix.

*Accessibility audit (2026-12-14).* `iOS/UITests/AccessibilityAuditTests.swift` runs `performAccessibilityAudit()` on every iOS screen: editor, suggestions, the translate sheet at its download question, Languages, Licences and keyboard setup. Each runs in light, dark and AX-XXXL, and every screen is saved as a screenshot. It ran on the iPhone 17 Pro; no simulator runtime is installed here.
- **Findings by run.** 80 → 67 → 35 → 4.
- **Fixed.**
  - The editor checked Spanish as English ("cómo" → "chum"). It now detects the language like the keyboard does, spells in that dictionary, applies the English phrase rules only to English, and passes the language to Apple Intelligence.
  - The accent had too little contrast as text. There is now `simpleAccentText`: #B02E00 in light mode and #FF8A5C in dark. The #C93400 fill stays, with white text at 5.3:1.
  - Cards broke words mid-word at large sizes. They now use a scaled width, go full width at accessibility sizes, and stack their buttons. At accessibility sizes the editor shows an "N suggestions" button instead of cards.
  - Grey headers and footers are now prominent headers or plain rows.
  - The licence text now reflows. Its step circles now scale.
  - "1 suggestions" now reads "1 suggestion".
- **Accepted exceptions, each with its reason in the test.**
  - Navigation-bar buttons: their Dynamic Type finding (the system shows the Large Content Viewer instead) and their glass contrast (black on white, about 18:1, but sampled on the translucent glass).
  - Contrast of text partly under the tab bar or past the screen edge.
  - Text-size and clipping predictions at the default size: they are checked in the AX-XXXL run, which found none.

*UI pass (2026-12-14).* The user's direction: Apple's own style, colour, light and dark themes, and translating EN⇄ES quickly.
- **Mac window.** Nogrammerly's three AppKit columns are replaced by SwiftUI (`MainView`, `MacEditorModel`, `MacTranslateView`):
  - a sidebar with Write, Translate and the Everywhere switch;
  - the document, with underlines in each job's colour, and edits applied through the text view so Undo works;
  - an inspector with a score gauge and suggestion cards with the job shapes;
  - a toolbar with Language, Translate, Rewrite and the inspector toggle;
  - Rewrite and Translate preview in sheets before anything changes;
  - the document is kept between launches.
- **Mac Settings.** A grouped SwiftUI form in the style of System Settings, with coloured icon tiles. Appearance is Automatic / Light / Dark, applied to `NSApp.appearance`.
- **Mac icon.** The new mark (circle, square, triangle), drawn by `script/draw_icon.swift`. It replaces Nogrammerly's purple pen, which `create_icon.sh` was still using.
- **iOS tabs.** Write, Translate and Settings.
  - **Translate** works like Apple's Translate: a language bar with ⇄ swap, recent languages first, recent-pair chips, Paste / Clear, and Copy / Share / Translate Back.
  - **Settings** has Appearance preview tiles and coloured icon tiles. Keyboard setup lives here now.
- **Shared.** `TranslationFlow` gained `init(from:to:)`, `swapLanguages()` and `swapped()`. `SimpleTranslator` gained `recentPairs` (`LanguagePair`). `AppAppearance` was added. There is now one target key, `SimpleTranslator.targetKey`.
- **Lint.** It checks the allowed text styles, and the icon rule now counts only SF Symbols with no VoiceOver label nearby. Both are at zero.
- **Review.** 2 Sonnet reviewers, each checked by a second agent, made 16 findings (14 confirmed, 2 plausible), all fixed.
- **Screenshots.** `SIMPLE_SCREENSHOTS=1 swift test --filter ScreenshotTests` draws the Mac window and Settings to `build/screenshots`.
- **Not done.**
  - The accessibility audit on the new iOS tabs (the tests are updated; it needs the phone).
  - Trying the Mac window by hand.

**Phase 6. Keyboard.**
- Nogrammerly's keyboard on SimpleCore, with the instant tier only: typing mode plus review mode (whole-message cards), as in the mockups.
- **Exit:** the release gates above pass on the oldest device.

**Phase 7. Release.**
- The compatibility matrix, README, CONTRIBUTING, PRIVACY, the notices, the notarized Mac build and the iOS App Store build.

*Progress (2026-12-14).*
- **Rewritten for Simple:** README (with real screenshots and build-from-source steps, since there are no releases yet), PRIVACY, CONTRIBUTING, the iOS README and the issue forms.
- **Compatibility list.** Its rows are labelled as Nogrammerly 1.5.x results until they are re-tested with Simple.
- **Fact-check.** 2 Sonnet checkers, each checked by a second agent, tested every claim against the code. 8 overstatements were corrected, and the guard got stricter: the model catalogue may name only Mozilla's two hosts, and `loadRequest` counts as a page load.
- **Still to do.**
  - The generated per-crate Rust notice file (`cargo about`).
  - A notarized Mac build and the App Store build.
  - Re-testing the compatibility list with Simple.

## Phase 0 results (2026-12-13)

Details are in `benchmarks/spikes/` (S1–S7, REVIEW.md and device-run-2026-12-13.md).

The Mac numbers come from an M3 under load, and the phone numbers from an iPhone 17 Pro, which is the best case. All of them must be re-checked on the M1 Air and the oldest supported iPhone before any becomes a CI gate.

**Adopted now**

| Area | Budget or decision |
|---|---|
| Harper binding | Hand-written C ABI (43-line header, 59-line wrapper). UniFFI is not used. harper-core 3.4.0 is vendored, because crates.io has only 3.2.0. |
| Harper speed | One dirty paragraph (≤1,000 chars): Mac p50 ~3–5 ms / p95 ≤8 ms; iPhone p50 1.8 ms / p95 2.2 ms. Lint per paragraph, never whole documents on the keystroke path (10k chars: 35 ms on Mac, 17 ms on iPhone). |
| Harper warm-up | Create the checker (~150–220 ms), then lint once with real typos (~20 ms). Do both at launch or keyboard load. Harper-core is patched (rust/vendor/README.md): spelling search stops at 3 edits, because building the 4-edit search took ~0.73 s, and the search builders are shared across threads instead of one set per thread. Before the patch, the warm-up took ~0.76 s and the keyboard's first check waited for it (936 ms on device, 2026-12-13). |
| Harper memory | ~105 MB after creation; ~155 MB on iPhone after the first unknown word. It ran inside the keyboard on the iPhone 17 Pro (Simple Keyboard footer, 2026-12-13). Older devices are unknown. |
| System spelling | NSSpellChecker on one serial queue: ≤5 ms per paragraph. UITextChecker: ~1.5–2 ms per word warm. The system checkers find grammar in English only. |
| Language detection | NLLanguageRecognizer, reused: ~1–2 ms. Pass the full distribution as hints, never as a filter. It can't produce bs, ms or Cyrillic sr, so those come from a user setting. |
| Foundation Models | 2–4.5 s per paragraph on Mac, ~2 s on iPhone, so it is always a deferred layer. It works inside the keyboard on the iPhone 17 Pro. Short prompts take ~0.24 s warm. Check `supportsLocale` and the context size at run time. |
| Keyboard | Findings appear in layers: spelling and rules first, then Harper (prewarmed on its own actor), then Apple Intelligence. The reviewer opens first. |
| Bergamot on macOS | The engine lifts out with 5 seams, and its files are unchanged. WebContent uses ~430 MB at peak and ~350 MB steady. A detached web view is demoted about 5× after ~35 s, so tear it down after ≤20 s idle (re-boot takes ~0.5 s). Warm paragraph p95 is 320 ms. |
| Bergamot on iPhone (app) | Boot ~0.1–0.35 s; first translation ~0.2–0.3 s; warm p50 27 ms. |

**Still provisional**
- The keyboard memory ceiling on the oldest supported iPhone.
- Bergamot in the share extension: WebContent memory and whether it starts from an extension at all.
- The Accessibility budget (12 ms p50 / 20 ms p95 for native apps) and the 50 ms keystroke-to-underline gate. WebKit text areas are tight: their p95 adds up to ~58 ms.
- The real-app compatibility checklist (S5) and whole-message reading in real apps (S7).

## Decisions to confirm (defaults in bold)

1. Minimum OS: **macOS 14 / iOS 18.4**. BergamotKit's floor is 18.4. AI features need 26+.
   **Changed (14 Dec 2026): the iOS app, keyboard and share extension target iOS 26.** The plan's 18.4 floor
   was kept for BergamotKit and SimpleCore, but the app targets were built, audited and tested only on iOS 26
   (the only test device runs it). Supporting 18.4 again means: lower `deploymentTarget` in `iOS/project.yml`,
   fix whatever no longer compiles, check every iOS 26 API has its `#available` fallback, and run the
   accessibility audit on an iOS 18 device. Until then the App Store listing would say iOS 26.
2. Mac distribution: **Developer ID, not the Mac App Store**, unless S5 shows the Accessibility APIs work in a sandbox.
3. "Our UI rules" means **Tero Overlay's rules plus the iOS addendum**. Palette: **system semantic colours, with TideKit `ink` / `canvas` as the accent**.
4. Project licence: **MIT**. Apache-2.0 is the alternative, for its patent grant.
5. Models: **Mozilla Remote Settings directly, with a bundled snapshot fallback** and no self-mirror.
6. Reference hardware: **M1 MacBook Air; the oldest iPhone on iOS 18.4 for the keyboard; iPhone 15 Pro for AI**.
7. TideKit: **never in extensions**. An extension-safe `TideKitCore` split would be a separate change to TideKit.

## Progress, 14 Dec 2026 (browsers, menu bar, signing)

- Mac, everywhere: a plain click on an underline opens a suggestion card (fix in the job's colour, why,
  Rewrite Sentence, Ignore, Add to Dictionary); right-click keeps the menu. Underlines differ by job (wave,
  line, dots). The field button and the menu-bar icon show the app mark.
- Browsers: Firefox and its forks, Dia, Atlas, Comet and other Chromium browsers are recognised (bundle ID or
  Chromium's renderer helper); the accessibility flag is released a minute after a browser leaves the front,
  and cleared after a crash; rich web editors are followed to their editable ancestor; replacements read the
  selection back and paste when an editor reverts; long fields are checked a window at a time; marks hide while
  a page scrolls; browser chrome outside the toolbar is skipped; ⌘V follows the keyboard layout. Untested in
  real browsers (needs the user's Accessibility grant): see COMPATIBILITY.md.
- Mac: Simple stays in the menu bar when its windows close and leaves the Dock ("Never Show in the Dock"
  takes effect at once). Rewrite, Translate and Setup are SwiftUI cards and windows.
- Translation engine: a detached Bergamot web view is replaced every 25 s between chunks of a long batch.
- Rust licence notices for all 221 crates are generated (scripts/rust-notices.sh), bundled and shown in
  Open-Source Licences; guards.sh checks they cover the build.
- Apple account: App Group registered and on (app and share extension), explicit App IDs and development
  profiles (scripts/ios-device.sh), Developer ID Application certificate, notarytool profile "simple-notary"
  (script/release_mac.sh notarizes and staples).
- CI: scripts/bench-compare.sh runs the keystroke benchmark on base and branch for pull requests.
- iPhone: Translate takes the selection when there is one.
