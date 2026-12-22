# Keyboard review mode

The Simple keyboard reads the text around the cursor, finds spelling, grammar and style issues on the device, shows the top fix above the keys, and opens a review mode with one card per issue. It runs with `RequestsOpenAccess = NO`, no network and `APPLICATION_EXTENSION_API_ONLY`.

## What was built

| Area | Files |
|---|---|
| Harper bridge | `rust/harper-bridge/` (C ABI, copied from spike S1, Apache-2.0, `harper-core` 3.4.0 only); `rust/vendor/` (the 3.4.0 sources, because 3.4.0 is not on crates.io); `scripts/build-harper-xcframework.sh`; `Vendor/HarperBridge/{harper_bridge.h,module.modulemap}` (kept), `HarperBridge.xcframework` (gitignored) |
| HarperKit | `Sources/HarperKit/HarperKit.swift` (about 60-line wrapper), `ChatProfile.swift` (Nogrammerly's 63 disabled rules and 50 chat words). `Package.swift` adds the target only when the xcframework exists, so `swift test` still works without it. |
| Shared logic (SimpleCore, tested) | `ReviewIssue.swift` (issue model, `IssueMerge`, `IssueShift`, `IssueContext`), `TextContext.swift` (`TextContextProxy`, `TextReading`, `WholeMessageReader`, `FixApplier`), `LanguageHysteresis.swift`, `SystemSpelling.swift` (`UITextChecker` in slices), `AIWriter.isAvailable(forLanguage:)` |
| Keyboard | `KeyboardTextReader.swift` (reads, debounce, whole message), `KeyboardChecker.swift` (the actor), `ReviewSession.swift`, `ReviewPanel.swift`, `SuggestionBar.swift` (top fix and "N issues"), `IssueStyle.swift` (shapes and colours), `KeyboardLog.swift`, `KeyboardViewController.swift` |
| Tests | `Tests/SimpleTests/{ReviewIssueTests,WholeMessageTests,LanguageHysteresisTests,FakeTextProxy}.swift`, `Tests/HarperKitTests/` |
| Notices | `THIRD_PARTY_NOTICES.md` (Harper, bridge crate licences, what is unverified) |

## How the layers decide

1. **Read.** On `viewWillAppear` and `textDidChange` (debounced 400 ms, outside the key tap) the keyboard reads `documentContextBeforeInput + selectedText + documentContextAfterInput` and notes the caret offset. It never moves the caret by itself. Secure fields give no text.
2. **Language.** `NLLanguageRecognizer` once per message with the S6 rules: under 25 characters keeps the previous language, confidence under 0.7 keeps it, a switch needs two agreeing checks of 40+ characters at 0.9+ (or one of 120+). The user's languages only break close calls; they are never passed as a partial hint set.
3. **Always:** `UITextChecker` (main actor) in 300-character slices with a yield between them, skipping numbers, `@`, URLs, short all-caps words and the chat words; the local `WritingEngine` rules for English, keeping only rules that offer a replacement.
4. **Harper, English only.** Runs on its own actor (`HarperWorker`) so it never delays the instant layer. It is loaded and warmed up (one unknown-word lint, paying Harper's ~0.5 s one-time cost) as soon as the keyboard loads, when `os_proc_available_memory()` reports at least 160 MB (`HarperWorker.memoryThresholdMB`). Results are shown in layers: spelling and rules first, then Harper, then Apple Intelligence. Otherwise it is skipped and the reason ("low memory") shows in the footer. Memory before and after the load is logged. The chat profile is applied. A Harper spelling finding is kept only if the system speller also flags the word (the system speller knows names).
5. **Apple Intelligence, deferred.** Runs when `AIWriter.isAvailable(forLanguage:)` is true (availability and `supportsLocale`). It runs for every language except English when Harper ran; `aiProofreadsEnglish` is currently `true` because Harper alone missed "we met", "though" and "sends" in the test sentence. Its result is merged when it arrives; every failure yields no findings.
6. **Merge.** Overlapping findings are dropped by priority: Harper, then system spelling, then rules, then Apple Intelligence. Ranges are UTF-16 into the collected text.

**Check whole message** (button in review mode) walks the caret with `adjustTextPosition` in chunks equal to the context just read, steps over one character where a host returns nothing at a paragraph start, collects at most 10,000 characters in at most 1.5 s, then moves the caret back and verifies the context. It is skipped when text is selected (moving the caret would drop the selection).

**Accept** moves the caret to the end of the wrong range, re-reads the context and checks that it ends with the wrong word, then deletes it, types the fix and moves the caret back, shifting later ranges by the length change. If the check fails with UTF-16 offsets it retries with character offsets (emoji), and if that fails too it undoes the move, changes nothing and marks the card "Couldn't apply". The card then offers only Ignore.

## Known risks

- **Memory.** S1 measured 88-112 MB resident for Harper. The extension's real ceiling on the oldest supported iPhone is S2, which has not been measured. The 160 MB threshold is a first guess; check the log lines `harper load ... free N MB before, M MB after`. The `.xcframework` is 511 MB because the Rust library is not stripped; the linked app is far smaller.
- **Proxy offsets.** `adjustTextPosition` is documented in characters; hosts differ for emoji. The context check before deleting is the safety net. A wait of 40 ms after each move is a guess: slow hosts may need more and would show "Couldn't apply".
- **Short context.** Some apps return only the current paragraph, a few hundred characters, or nothing at all (web views, some chat apps). Without "Check whole message" only that window is checked. Mail and Notes are expected to be fine; unmeasured here (spike S7 did not run).
- **Caret jumps.** Whole-message collection moves the caret; the host may flash or scroll, and the host's own autocorrect or selection UI may react. It restores the caret but cannot restore a selection.
- **Harper coverage.** In the test sentence Harper flags only `thursday` and `realy`. Agreement and word-choice errors come from Apple Intelligence, which needs Apple Intelligence hardware and a supported language. Without it those errors are not reported.
- **Memory of Apple Intelligence in the extension** is S3's open question (not measured on device).
- **Ignored words** live only in memory for the keyboard process; they come back after the keyboard is dismissed. A keyboard without Full Access cannot write to the App Group.
- **Licences.** `rust/vendor` holds 36 MB of Harper sources and is not yet tracked in git. Crate licence texts for the non-Apache dependencies are not bundled (see `THIRD_PARTY_NOTICES.md`). Three crates are MPL-2.0.
- **Not verified on screen.** The UI was built and installed but not driven; layout at the largest Dynamic Type size and in dark mode is unchecked.

## Test it on the phone

The build `app.simplewrite.ios` is installed on the iPhone.

1. Settings > General > Keyboard > Keyboards > Add New Keyboard > **Simple Keyboard**. Do not turn on Allow Full Access; it is not needed.
2. Open Notes, Messages or Mail, tap a text field, press and hold the globe key and choose **Simple Keyboard**.
3. Type: `Can we met on thursday? I realy want to go though it before we sends it.`
4. After about half a second the bar shows a fix chip (for example `realy → really`) and an **N issues** capsule with a shape per kind (red circle spelling, blue square grammar, green triangle style).
5. Tap the chip to apply that fix, or tap the capsule to open review mode: one card per issue with the wrong text struck and the fix in bold, **Accept** / **Ignore**, **Accept All**, and "2 of 5". Accept all and the card becomes **Looks good**. **Keys** returns to the keyboard.
6. In review mode tap **Check whole message** for text that is longer than the context window (paste a few paragraphs first). The cursor may jump briefly and returns.
7. The footer shows the engines that ran, for example `Harper · Spelling · Apple Intelligence pending`; debug builds add `N MB free`.
8. Logs: Console.app, filter subsystem `app.simplewrite.keyboard` (read lengths, timings, memory, engine decisions; never text).

## Build, test and lint results

Run on 2026-12-13.

- `scripts/build-harper-xcframework.sh`: built `Vendor/HarperBridge/HarperBridge.xcframework` for ios-arm64, ios-arm64-simulator and macos arm64+x86_64 (about 15 minutes cold).
- `swift test`: 121 tests in 19 suites (SimpleTests) plus 4 tests in 2 suites (HarperKitTests), all passed. One earlier run failed `HarperIntegrationTests.restartsOnceThenGivesUp` (the existing macOS harper-ls restart test); two later full runs passed, so it looks flaky and is unrelated to this change.
- `scripts/lint.sh`: passed. Budgets lowered: `.systemFont(ofSize:)` 36 to 34, `Image(systemName:)` 6 to 5. No budget rose.
- `xcodegen` and `xcodebuild -scheme SimpleiOS -configuration Debug -destination id=<device udid> -allowProvisioningUpdates`: BUILD SUCCEEDED (team 5C8PP9LUM2).
- `devicectl` install and launch of `app.simplewrite.ios` on the iPhone: succeeded (the phone was unlocked). The keyboard has not been exercised in a host app by this run.

## Review

Code review of the first implementation. Fixed in place; `swift test` (122 + 4), `scripts/lint.sh` and the device build pass.

Fixed:
- **Last keystroke not checked.** After our own edit `stayQuiet` made scheduled reads return silently, so a keystroke inside that 600 ms window was never checked. The read now waits out the quiet window and then runs (`KeyboardTextReader.scheduleRead`).
- **Stale report after a fix.** A check that was running (or whose report was dropped while applying) delivered ranges for the text from before the fix, so fixed issues reappeared and Accept hit "Text changed". `finishApply()` now re-runs the check on the updated snapshot (`KeyboardViewController`).
- **Accept guard too weak.** Only "text before the caret ends with the wrong word" was checked. It now also compares up to 24 characters before the word with the snapshot (`FixApplier.matches`, tested), so a repeated word cannot be mistaken for the target.
- **Caret left off after whole-message collection.** If the host counted offsets differently (emoji) or clamped a move at the start or end, the caret came back a few characters off and nothing corrected it. `WholeMessageReader.repairCaret` derives the shift from the text around the caret, moves once, keeps the move only if the text before the caret matches, and otherwise undoes it. `caretRestored` reports the result.
- **"Check whole message" touch target** was under 44 pt; the footer row now has a 44 pt minimum height.

Checked, no change needed: Harper loads once on the actor, never on the main thread, and a low-memory skip retries later; `UITextChecker` runs in 300-character slices with yields; Harper findings, AI ranges and `IssueContext` are bounds-checked; log lines contain only lengths, timings, source names and fixed reasons; no network, `UIApplication.shared` or Full Access.

Left open:
- Memory threshold (160 MB), the 40 ms settle delay and Apple Intelligence memory in the extension are still unmeasured. `AIWriter.prewarm()` runs in `viewDidLoad` on every keyboard appearance and may cost memory in the extension; measure before keeping it.
- `ChatProfile.disabledRules` switches off `ExpandThough` and `ExpandThrough`, which is why Harper misses "though" for "through". That is the inherited chat profile, left as it is.
- `repairCaret` cannot repair a caret that landed at a paragraph start (empty context), and the whole-message walk still counts in UTF-16 units. A selection cannot be restored.
- In the simulator `os_proc_available_memory()` may return 0, so Harper would be skipped there; test on the device.
- Not driven in a host app or checked on screen, as before.


## Speed changes (2026-12-13, after the first device test)

- Findings appear in layers: the instant layer (system spelling and rules) shows first, then Harper, then Apple Intelligence. Before this change, everything waited for Harper's load and its first unknown-word lookup.
- Harper is prewarmed in `viewDidLoad` on its own actor.
- The word at the cursor is hidden only within 1.2 s of a keystroke. Review mode and an idle keyboard check it too. Before this change, a typo at the end of a message was never flagged.
