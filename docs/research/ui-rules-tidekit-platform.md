# Research report: UI rules, TideKit, and platform facts (read-only, nothing modified)

Today is 2026-12-13. Local paths are under `~/Projects`, abbreviated `AVC/`. Anything I could not confirm is marked UNCONFIRMED.

## Task A.1: Our UI rules

**Only written copy:** `AVC/Tero Overlay - macOS/CLAUDE.md`, section "UI rules (enforced by scripts/lint.sh)" plus "Style". Target is macOS 26 / Swift 6.3 / SwiftUI / Liquid Glass.

### Rules and how lint enforces them

`AVC/Tero Overlay - macOS/scripts/lint.sh` is plain grep over `Sources/TeroOverlay`. It skips comment lines. Rules are either "hard" (any hit fails) or "budgeted" (a count that may only go down; at zero it is promoted to hard).

| Rule (CLAUDE.md) | Lint enforcement |
|---|---|
| No `.font(.system(size:))`. Use text styles `.title3 .headline .body .callout .subheadline .footnote .caption .caption2`. | BUDGET 3, pattern `\.system\(size:`. The 3 allowed hits are inside DesignSystem components. |
| No `Notification.Name("…")` for app events. Use `OverlayRouter`. NotificationCenter is for system events only. | BUDGET 2, pattern `Notification\.Name\("[a-z]+[A-Z]`. Reverse-DNS names are excluded. |
| No `.white.opacity` / `.black.opacity` for chrome (it inverts wrongly in light mode). Use `Tero.hairline`, `Tero.cardFill`, `.separator`, `.fill.tertiary`. | HARD. |
| No `try!`, no force-unwrapped optionals outside tests. | `try!` is HARD. Force-unwrap `!` has NO lint rule (convention only). |
| Radii from the scale: `Tero.rControl` 8, `Tero.rCard` 12, `Tero.rSheet` 22, or `Capsule()`. | HARD only for `cornerRadius: [0-9]+`. Other forms such as `RoundedRectangle(cornerRadius: x)` with a variable are not caught. |
| Spacing from `Tero.space` (4/8/12/16/24). | NOT linted. |
| Glass is for chrome only (orb, sheet, toolbar, composer). Content uses `.fill.tertiary` or a material. Each surface carries its own `.glassEffect`. | Only the container part is linted: `GlassEffectContainer *[({]` BUDGET 1 (ChatView toolbar). "Glass only for chrome" is NOT linted. |
| Every icon-only button needs `.accessibilityLabel`, not just `.help`. | A proxy only: BUDGET 81 on every `Image(systemName:)`. It does not check the label. |
| Animations use `.smooth` / `.snappy` and check `accessibilityReduceMotion`. | NOT linted. |
| Style: one file per primary type. Comments say why, not what. | NOT linted. |
| Style: `@Observable @MainActor final class …Store`, injected via `.environment`, not `.shared` in a view. | NOT linted. |
| Style: long work is `nonisolated` or on a background actor, never `@MainActor`. | NOT linted. |
| Style: no work inside a SwiftUI `body`. | NOT linted. |

Other lint hard rules that are not UI:
- No `bytes.lines` or `.lines {` in SSE parsing.
- No `NSAppleScript(`.

Related "landmines" in CLAUDE.md that affect any glass UI:
- **Never wrap content in `GlassEffectContainer`.** Everything inside renders pixelated. Check rendering with `./scripts/capture.sh`.
- **Do not rebuild the SwiftUI host to change panels.** Mutate state objects instead.
- **Every poll needs an end.** Use the shared Poller.
- **Keychain queries need `kSecUseDataProtectionKeychain` and must not run before the first frame.**

The Security invariants (E2E key memory-only, default-deny consent, encrypted caches) are Tero-specific. Two carry over to a privacy-first writing assistant: nothing sensitive on disk in plaintext, and never write a plaintext backup of an encrypted file.

### Do the other apps encode the same rules?

I found NO `lint.sh`, `.swiftlint.yml`, or `CLAUDE.md` in The Browser, Plain, or Plain Everywhere (find over each tree, excluding `build` and `node_modules`). The Browser has `scripts/` with only icon, submit, and ad-block test scripts. Plain has `scripts/` with only icon, release, and translate/blocker test scripts. So the Tero rules are not enforced anywhere else.

Each app has its own tokens, and they disagree with Tero's scale:

| App | Tokens and location | Values |
|---|---|---|
| The Browser | `AVC/The Browser/Sources/BrowserUI/DesignSystem/DesignSystem.swift` (1114 lines), enum `DesignTokens` | Radius: tile 16, card 28, cascadeCard 18, chip 12. Spacing: barHorizontalInset 10, barBottomInset 2, barItemSpacing 10, fieldHorizontal 14, fieldVertical 10, capsuleFieldHorizontal 16, capsuleFieldVertical 14, tileGrid 16, section 24. Size: circleButton 44. Shadow: opacity 0.18, radius 12, y 4. strokeOpacity 0.18. |
| Plain | `AVC/Plain/App/Views/Components.swift`, enum `Brand` | `cardRadius` 26, hard-coded `cornerRadius: 18` (lines 328, 351), `Font.system(size: 36, weight: .bold)` (line 66), `.black.opacity(0.15)` shadow (line 167). All of these would fail the Tero lint. |
| Plain Everywhere | `AVC/Plain Everywhere/App/Views/Components.swift` and `Sheets.swift` | Same pattern as Plain. I did not read them in detail. |
| Count | `cornerRadius: [0-9]` across The Browser, Plain, and Plain Everywhere sources | 41 hits, with no radius scale enforced. |

**Verdict: the rules do not agree.**
- Tero is the only enforced rule set. Its scale is 8/12/22 for radii and 4/8/12/16/24 for spacing.
- The Browser (16/28/18/12) and Plain (26/18) use different radii.
- TideKit uses capsules for every button, chip, and pill, and keeps each effect's own radii for cards and sheets. This is written in `AVC/TideKit/docs/CONVENTIONS.md` section 9: "Every button and pill is fully rounded. This overrides specs", with icon-only buttons as circles.

### Conflicts with iOS and with each other

1. **Glass floor.** Tero targets macOS 26 and uses `.glassEffect` unconditionally. The Browser's glass helper is `if #available(iOS 26.0, macOS 26.0, *)` with a material fallback (`DesignSystem.swift` lines 53–119). TideKit targets iOS 17+ / macOS 14+. If the iOS app supports below 26, we need a fallback. UNCONFIRMED: the iOS deployment target of the new app.
2. **Glass in the keyboard extension.** The keyboard surface is system-hosted. Glass over content is unnecessary there; use materials and the system keyboard look.
3. **Radii.** Tero `rControl` 8 versus TideKit "buttons are capsules". Suggested reconciliation: buttons and chips are capsules (satisfies both, since Tero allows `Capsule()`); cards use 12, sheets use 22. Both rules allow this.
4. **Spacing.** The Tero scale `space` 4/8/12/16/24 has no 10 or 14, but The Browser uses 10 and 14. iOS tap targets need at least 44 pt (TideKit CONVENTIONS section 4; The Browser `Size.circleButton` is 44). Tero has no minimum, so it needs an iOS addendum.
5. **Text styles.** The Tero text-style rule works on iOS and adds Dynamic Type. This matters for the keyboard suggestion bar, which has a fixed height.
6. **`.white.opacity` / `.black.opacity` ban.** It works on iOS. Plain's shadow violates it, so do not copy Plain's code.
7. **`OverlayRouter` rule.** It references a Tero-specific type. The new project needs its own equivalent event router.
8. **Colour.** Tero uses `.separator`, `.fill.tertiary`, `Tero.hairline`, and `Tero.cardFill`. TideKit uses `TideColor.ink` / `canvas` (green-tinted). The Browser uses neutral white/black only for rims ("strictly NEUTRAL", `DesignSystem.swift`). Decide which palette the writing assistant uses.
9. **Reduce Motion.** Both Tero and TideKit require it.

**Recommendation:** write a new `CLAUDE.md` and `scripts/lint.sh` for this repo by copying Tero's hard/budget framework. Add iOS rules: 44 pt tap targets, Dynamic Type, no `UIApplication.shared` in extension targets, and no Metal in the keyboard. Add a latency-budget check (see the planning summary).

## Task A.2: TideKit

Sources: `AVC/TideKit/README.md`, `Package.swift`, `docs/CONVENTIONS.md`, `Sources/TideKit/`, `docs/effects/*.md` front matter.

### Platforms and structure
- Swift package, `swift-tools-version: 5.10`, product `TideKit`, **iOS 17+ and macOS 14+**, no dependencies (`Package.swift`). SwiftUI plus Metal shaders in `Sources/TideKit/Shaders/*.metal`, loaded from the package's own bundle via `Bundle.module`.
- Shaders: TideGlassPullPane, TideHalftonePlate, TideLiquid, TideMetalCardCarousel, TideReededGlass, TideReveal, TideTetheredBlobs. These need an Xcode build, not plain `swift build`.
- 72 effects in total (README). `Sources/TideKit/Effects/` has about 70 folders.
- It has a web half (`web/tidekit.js`, `web/tidekit.classic.js`, custom elements). **Not needed here.**
- Public conventions (CONVENTIONS.md section 4):
  - Every effect reads `accessibilityReduceMotion`.
  - Hit targets are at least 44 pt on iOS.
  - Continuous animations pause when off screen through `onTideVisibilityChange`.
  - Look right in light and dark.

### Palette (`Sources/TideKit/TideColor.swift`)
There are only two tokens:
- `TideColor.ink`: #0B1714 in light mode, #EEF5F1 in dark mode.
- `TideColor.canvas`: #F2F5F3 in light mode, #070F0D in dark mode.

Helpers are `Color(tideHex:opacity:)` and `Color(tideLight:dark:)`. Use tints such as `TideColor.ink.opacity(0.1)`.

README says "thebrowser.eu palette by default". The Tero and Browser tokens are separate.

### Effects that plausibly apply to a writing assistant

All names come from the `docs/effects/*.md` front matter. "Placement" is my proposal.

| Effect (Swift type) | Summary from docs | Placement |
|---|---|---|
| `TideOrb` (thinking-orb) | Dotted sphere with states: thinking, searching, writing, listening, connecting. Uses Canvas + TimelineView (`TideOrb.swift` line 112). No Metal in its own file. | "Thinking" indicator during an Apple Intelligence rewrite or translation download. Menu-bar popover and iOS app. |
| `TideStatusPill` | Soft pill carrying an async action through checking, success, or failure and back. | "Check / Rewrite / Apply" button with state. Suggestion card and iOS app. |
| `TideMorphingLabel` | Pill whose text changes letter by letter. | Language chip ("EN → DE" and "Detected: Español"). Menu bar and iOS. |
| `TideSplitChips` | One chip splits into two; tap folds back. | Accept / Dismiss on a suggestion, or "Rewrite" splitting into tone options. |
| `TideStretchToggle` | Capsule on/off switch. | Settings toggles (per-app, per-language). Replace the stock Toggle only if the Tero rules allow it. |
| `TideAppearanceSwitch` | Hold to shrink the page and flip light/dark. | Optional, settings only. Low value. |
| `TideDropTray` | Recessed file drop zone, files become sheets that fill with ink while uploading. | Import a document to check or translate (iOS app, Mac window). |
| `TideRedlineCompare` | Split or inline word-level diff, previous/next change buttons, 2000-word paragraph limit. | **Highest fit.** Before/after view for rewrites and translation, and for review of all changes in the iOS app and Mac window. Pure SwiftUI (no Metal). |
| `TideInkStream` | Streamed text where each word settles in from blur. Append-only. | Streaming display of a rewrite result from the Foundation Models stream. |
| `TideMarkerSweep` | Hand-drawn highlights, underlines, and rings over phrases. | In-app editor and onboarding. **Not** for system-wide underlines (those are our own overlay windows). |
| `TideToastDeck` | Stacked toasts. | "Applied", "Undo", "Model downloaded". |
| `TideSlidingSegmentControl` | Segmented control with sliding pill. | Tone selector (formal / friendly / concise), Check mode. |
| `TideGlideHighlight` | Shared capsule highlight gliding across list items. | Suggestion list hover/selection in the Mac popover. |
| `TideCitationPeek` | Chips in running text that grow into a source card. | Possible fit for "why this suggestion" explanations. |
| `TidePromptWell`, `TideToolCallCard` | Composer and agent tool-call card. | Probably not needed. |
| `TideVoiceCapsule` | Mic circle to capsule with a waveform. | Not needed. |
| `TideGauge`, `TideRadarChart`, `TideOdometer`, `TideSegmentedLineChart` | Data effects. | Possible for a stats page. **Do not use anything that implies telemetry.** |
| `TideCornerSnapPanel` | Floating panel snaps into a corner and collapses to a button. | Possible for the Mac floating suggestion panel. Check it against the system-wide overlay design. |

### Effects that must NOT go into a keyboard extension
- **All Metal-based effects.** Every file that uses `TideShaders` / `ShaderLibrary`: GlassPullPane, GooeyConfirm, HalftonePlate, MetalCardCarousel, ReededGlass, TetheredBlobs, TideLiquid, TideReveal. Metal shaders and `Bundle.module` loading add memory and extension risk.
- **`TideTiltPlateSensor.swift` line 17** uses `UIApplication.shared.connectedScenes`. `UIApplication.shared` is unavailable in app extensions.
- **Continuous-animation effects**, which drive TimelineView frames: TideOrb (Canvas + TimelineView), InkStream, and others. They are not shader-based but cost CPU/GPU in a memory-constrained process. Avoid them in the keyboard.
- Safe in principle: pure SwiftUI static views (chips, pills). But see next.

### Can TideKit be linked into a keyboard extension safely?

No, not as one package.
- `Package.swift` has no `APPLICATION_EXTENSION_API_ONLY` setting. `Demo/project.yml` also has none (my grep for "EXTENSION_API" over `TideKit` found no hits). UNCONFIRMED whether the Demo project sets it elsewhere.
- Today's only `UIApplication` use is `TideTiltPlateSensor.swift:17`. If an extension target sets "Require Only App-Extension-Safe API" and links TideKit, that call fails the build, or the build warns.
- `TideColor.swift` also holds `enum TideShaders { static let bundle = Bundle.module; static let library = ShaderLibrary.bundle(bundle) }`. So the Metal bundle is part of even the colour file. The statics are lazy, but the resource bundle still ships with the extension.
- Binary size and memory: the whole package, with 72 effects and 7 shaders, is linked.

**Recommendation:** split TideKit into `TideKitCore` (colors, visibility, tokens only, no resources), `TideKitEffects` (for apps), and `TideKitMetal`. Or duplicate the two color tokens in our own core package. Opening that refactor is a separate decision. UNCONFIRMED: I did not build anything.

## Task B: Platform facts

### 3. Apple Foundation Models (state as of December 2026)

- **OS and availability.** `SystemLanguageModel` is available from iOS / iPadOS / macOS / visionOS **26.0** ([SystemLanguageModel docs](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel.md)). It has three model versions: 26.0–26.3, 26.4, and 27.0 (same page). The February 2026 update notes a new on-device model for 26.4; the June 2026 update notes another for 27 ([Foundation Models updates](https://developer.apple.com/documentation/updates/foundationmodels.md)). There is no model-version pinning API ([forum 833642](https://developer.apple.com/forums/thread/833642), June 2026, Apple frameworks engineer). Prompts must be re-tested on every OS release.
- **Devices.** Per [Apple's support page](https://support.apple.com/en-us/121115) (published November 5, 2026), iOS/iPadOS/macOS 27 support: iPhone 15 Pro and Pro Max, iPhone 16 or later, iPhone Air, iPhone Duo, iPad mini (A17 Pro and A20 Pro), iPads with M1 or later, Macs with M1 or later, and MacBook Neo (A18 Pro). Storage: up to 8 GB on most devices, up to 14 GB on high-end ones. `availability` has cases `.available`, `.unavailable(.deviceNotEligible)`, `.unavailable(.modelNotReady)`, and others.
- **Model sizes (June 8, 2026, [Apple ML research](https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models)).** AFM 3 Core is a 3B dense on-device model. AFM 3 Core Advanced is a 20B sparse on-device model that activates 1–4B parameters per request, "unlocked by and optimized for Apple's most capable Apple silicon systems". The page does not list which devices. A secondary source (dev.to) says iPhone 15 Pro and Pro Max and iPhone 16 or later run the 3B model; I could not confirm this on an Apple page, so it is UNCONFIRMED.
- **Supported languages (iOS/macOS 27).** The [Apple support page](https://support.apple.com/en-us/121115) lists, for iOS, iPadOS, and macOS: English, Danish, Dutch, French, German, Italian, Norwegian, Portuguese, Spanish, Swedish, Turkish, Vietnamese, Chinese (Simplified), Chinese (Traditional), Japanese, Korean. That is 16. The Apple ML page evaluates additional locales (Arabic, Finnish, Indonesian, Hebrew, Hindi, Malay, Polish, Russian, Thai, Ukrainian), but that is evaluation coverage, not confirmed shipping support. UNCONFIRMED whether the Foundation Models framework supports those at runtime; query the API at runtime.
- **Language API.** `SystemLanguageModel.default.supportedLanguages: Set<Locale.Language>` and `supportsLocale(_ locale: Locale = .current) -> Bool` (similar locales such as en-AU and en-NZ count as supported). There is no `isSupported(locale:)` in the docs I read; the name is `supportsLocale`. `respond(to:)` throws `LanguageModelError.unsupportedLanguageOrLocale` if it detects an unsupported language. Guardrails apply only to supported languages, and a short unsupported phrase mixed into supported text may not throw ([Supporting languages and locales](https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models.md)). The same page advises adding `"The person's locale is \(locale.identifier)."` to the instructions for non-US locales, and an explicit output-language instruction.
- **Context window.** Apple says "The on-device model has a 4K context window" ([forum 833642](https://developer.apple.com/forums/thread/833642), June 2026). The number 4,096 is also in the Feb 2026 updates page (#Playground). `SystemLanguageModel.contextSize` and `tokenCount(for:)` exist from 26.4. The window is shared by instructions, prompt, schema, and output. A longer-context `PrivateCloudComputeLanguageModel` exists but is **not on-device**, so it is out of scope for this project.
- **Latency.** I found no Apple-published figure for the current model on short rewrites. Evidence:
  - 2024 research: 0.6 ms per prompt token time to first token and about 30 tokens/s on iPhone 15 Pro (the older model; secondary source).
  - Apple DTS: throughput well below 20–30 tokens/s is abnormal ([forum 791993](https://developer.apple.com/forums/thread/791993), July 2025).
  - One developer saw about 1 s for basic generation; another saw 20+ s, which they attributed to schema compilation (unconfirmed by Apple).
  
  So a rewrite of a sentence (about 40 tokens) is plausibly 1–3 s. This is UNCONFIRMED and must be measured on device. Use `prewarm()`, reuse one session, stream, and keep schemas small.
- **Guided generation.** `@Generable` and `@Guide` work. Apple: "Guided generation broadly supports schemas as long as they can be represented in JSON ... the smaller the schema, the easier it will be for a model" ([forum 833642](https://developer.apple.com/forums/thread/833642)). The `@Generable` property names and descriptions are model inputs and must be in a supported language (same Supporting-languages page). A schema such as `[Correction{ original, replacement, reason, startOffset }]` is feasible. The model will not reliably give correct character offsets, so match the original text locally. This last point is my inference, not an Apple statement.
- **Concurrency and background.** The OS limits concurrent requests, and requests may be delayed or throttled/cancelled in background tasks on iOS ([forum 833642](https://developer.apple.com/forums/thread/833642)). On macOS, I could not confirm the "not rate-limited in the foreground" claim; it came only from a community reply, UNCONFIRMED.
- **App extensions and memory.** UNCONFIRMED. I found no Apple documentation or forum statement on `LanguageModelSession` in keyboard or share extensions, nor on its memory use. The model runs in a system service, so the extension's own memory may not hold the weights, but this is inference only. **Must be tested on a device**, including in a keyboard extension, before relying on it. The plan treats Foundation Models as app-only for iOS until proven.

### 4. NSSpellChecker and UITextChecker

- **NSSpellChecker** ([docs](https://developer.apple.com/documentation/appkit/nsspellchecker.md)):
  - `availableLanguages: [String]` and `userPreferredLanguages`.
  - `automaticallyIdentifiesLanguages`.
  - `requestChecking(of:range:types:options:inSpellDocumentTag:completionHandler:)` ("Requests that the string be checked in the background") and the synchronous `check(_:range:types:…)`.
  - `checkGrammar(of:startingAt:language:wrap:inSpellDocumentWithTag:details:)`.
  - `guesses(forWordRange:in:language:inSpellDocumentWithTag:)`, `correction(forWordRange:…)`, `learnWord`, `ignoreWord`.
  - `language(forWordRange:in:orthography:)`.
  - `uniqueSpellDocumentTag`, `closeSpellDocument(withTag:)`.
  - The docs say the app "needs only one instance" (`NSSpellChecker.shared`).
- **Thread safety:** the Apple page I fetched makes NO thread-safety statement. Apple's older thread-safety summary does not list it, and cocoa-dev posts say Apple documents no thread safety. Treat it as single-thread. Use `requestChecking` (its completion handler is the async path) or serialize all calls through one actor or queue. UNCONFIRMED whether a non-main dedicated thread is safe. Test under Thread Sanitizer.
- **Grammar languages:** the docs do not say which languages support `checkGrammar`. UNCONFIRMED. I did not find a list. Treat grammar as English-only until tested per language with `availableLanguages`.
- **Latency:** no Apple figures. UNCONFIRMED; measure.
- **UITextChecker** ([docs](https://developer.apple.com/documentation/uikit/uitextchecker.md)):
  - It is declared `@MainActor class UITextChecker`.
  - `class var availableLanguages`, `rangeOfMisspelledWord(in:range:startingAt:wrap:language:)`, `guesses`, `completions`, `learnWord`, `ignoreWord`.
  - Also has `requestGrammarChecking(of:range:waitForAllResults:completionHandler:)` and `ignoreGrammarRange`.
  - So on iOS spell checking is main-actor-bound by declaration; budget the main-thread time or hop to the main actor in short slices.
  - Per-language grammar support is UNCONFIRMED.
  - In a keyboard extension it is usable (it is UIKit); I did not verify its memory.

### 5. NLLanguageRecognizer and NLTokenizer

- Per the [NLLanguageRecognizer docs](https://developer.apple.com/documentation/naturallanguage/nllanguagerecognizer.md): available since iOS 12 / macOS 10.14. It identifies the script first, then the language. It is "most reliable for longer passages"; accuracy is lower for very short inputs, and some text has no well-defined answer. For short text use `languageHypotheses(withMaximum:)` instead of `dominantLanguage`. Bias with `languageHints` (a dictionary of language to probability, e.g. from the user's preferred languages) or limit with `languageConstraints`. "Don't use an instance ... from more than one thread simultaneously" (one instance per actor).
- Cost: no Apple numbers. UNCONFIRMED; it is a small model and should be sub-millisecond for a sentence, but measure.
- Design implication: per-sentence detection will be wrong on short strings, so detect per field first, with hysteresis, and constrain by the user's keyboard and preferred languages. Switch a sentence's language only on high confidence.
- `NLTokenizer(unit: .sentence)` is the right tool for sentence splitting. I did not fetch its page; the claim is from general knowledge, UNCONFIRMED against current docs.

### 6. iOS keyboard extensions

- **Memory limit.** UNCONFIRMED. Apple publishes no figure. Evidence:
  - A 2015 Stack Overflow answer: about 30 MB, then killed after low-memory events.
  - A forum report: a crash log showing a 50 MB limit, from a non-keyboard extension ([thread 713490](https://developer.apple.com/forums/thread/713490)).
  - One forum reply claims 120 MB from iOS 17.
  - [Forum 743534](https://developer.apple.com/forums/thread/743534) (December 2023, no replies): keyboards silently killed on iOS 17 and later, threshold an "open secret", no Apple answer.
  - Plan for a budget of about 40 MB resident until measured on the oldest supported device.
- **Open access** ([Apple docs](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard.md)):
  - Without `RequestsOpenAccess`: no network, no writing to the shared App Group container, but **read-only access to the containing app's shared containers is allowed**, and there is "no access to microphone and speaker".
  - With it: shared container writes, network, Contacts and Location with permission. Users must turn on "Allow Full Access" in Settings and know their keystrokes are available to the developer.
  - Design implication: the keyboard can read models and dictionaries that the app downloaded into the App Group, with **no Full Access**. This fits "no account, no telemetry" (do not request Full Access).
  - A forum thread reports microphone does not work even with Full Access ([thread 821235](https://developer.apple.com/forums/thread/821235), April 2026, no reply).
- **`UITextDocumentProxy`** ([docs](https://developer.apple.com/documentation/uikit/uitextdocumentproxy.md)): `documentContextBeforeInput`, `documentContextAfterInput`, `selectedText`, `documentInputMode`, `documentIdentifier`, `adjustTextPosition(byCharacterOffset:)`, `setMarkedText`, `unmarkText`, plus insert/delete via UIKeyInput. The docs state no window size for the context. Commonly cited behavior is that the context is limited to the current paragraph or a few hundred characters; this is UNCONFIRMED here, so measure it on device. No full-document access.
- **Underlines in the host app:** not possible. A keyboard extension cannot draw into the host app's text view. UI options are the suggestion bar above the keys (inside the keyboard's own view), replacing text through the proxy, and marked text via `setMarkedText` (which looks like a composition underline, not an error underline; use with care).
- **Foundation Models in a keyboard extension:** UNCONFIRMED (see section 3). Treat as not allowed until tested.

### 7. macOS Accessibility constraints

- **Sandbox / Mac App Store.** Apple DTS (Quinn, [forum 756130](https://developer.apple.com/forums/thread/756130), May 2024, accepted answer): "Sandboxed apps do not have access to all the Accessibility APIs"; asked whether `AXUIElementCreateApplication(pid)` works in a sandboxed app, the answer was "No." One developer reports shipping two Mac App Store apps that request Accessibility, but that is a user report, not Apple. Conclusion: system-wide Accessibility underlines mean **ship outside the Mac App Store** (Developer ID, hardened runtime, notarized, as in `Tero Overlay - macOS/scripts/release.sh`). `CGEventTap` event monitoring is allowed in a sandbox but is not enough for reading and positioning. A forum thread also reports Accessibility permission failing in sandboxed menu-bar apps ([810677](https://developer.apple.com/forums/thread/810677)).
- **`AXObserver` notifications:** I fetched no Apple source for this. From general knowledge (UNCONFIRMED here): `kAXValueChangedNotification`, `kAXSelectedTextChangedNotification`, `kAXFocusedUIElementChangedNotification`.
- **`kAXBoundsForRangeParameterizedAttribute` reliability:** I found NO source in this research. UNCONFIRMED. Commonly reported as inconsistent in Chromium/Electron, terminals, and custom text engines. It needs a per-app capability probe and fallback (e.g. suggestion popover without inline underline). Must be tested app by app.
- **Secure Input / password fields:** UNCONFIRMED against Apple docs. WebKit sources show AX secure text fields expose masked values ([WebKit bug 253390](https://bugs.webkit.org/show_bug.cgi?id=253390)) and normally do not support parameterized attributes ([bug 135568](https://bugs.webkit.org/show_bug.cgi?id=135568)). Design rule: skip any element with subrole `AXSecureTextField`, and pause when `IsSecureEventInputEnabled()` is true.
- **Reliability quirks:** `AXIsProcessTrusted` returns wrong or inconsistent values in some versions ([727984](https://developer.apple.com/forums/thread/727984), [794253](https://developer.apple.com/forums/thread/794253)). Poll and re-check.

### 8. Apple Writing Tools

- Per WWDC24 session 10168 "Get started with Writing Tools" (via search results; I did not fetch the transcript):
  - UITextView, NSTextView, and WKWebView get it automatically.
  - `writingToolsBehavior` can be set to `.limited` or `.none`.
  - Full experience needs TextKit 2; TextKit 1 gets a limited panel.
  - Custom views use `UIWritingToolsCoordinator`.
  - `writingToolsIgnoredRangesIn` is a delegate method for ignored ranges.
  - A forum report says a global `UITextView.appearance.writingToolsBehavior = .none` crashed on iOS 18.1.
- Overlap: Writing Tools (Proofread, Rewrite) is system-wide and Apple-owned. It overlaps our rewrite and proofread features, but it is invoked by the user from the Edit menu, not live underlines. It does not conflict technically with Accessibility overlays. We cannot disable it in other apps. In our own views, set behavior explicitly. UNCONFIRMED: whether Writing Tools can be invoked from a third-party keyboard (I believe not; not verified).
- Positioning: our value is continuous underlines, no account, per-language checking, and translation; Writing Tools is on-demand and Apple Intelligence-gated.

## Gaps that need a device or lab test (UNCONFIRMED above)
1. Keyboard extension memory ceiling per device and OS.
2. Foundation Models in keyboard and share extensions.
3. `checkGrammar` / `requestGrammarChecking` language coverage.
4. `kAXBoundsForRangeParameterizedAttribute` coverage per host app.
5. NSSpellChecker off-main-thread behavior.
6. Foundation Models latency for short rewrites on the target devices.
7. `UITextDocumentProxy` context window size.
8. Whether TideKit builds with extension-safe API flags (not tested).