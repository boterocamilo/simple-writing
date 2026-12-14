# Contributing

Thanks for helping make Simple better. Issues and pull requests are welcome.

## No code needed

- **Try it in the apps you write in.** Tell us whether Simple's underlines and fixes work there,
  with the app compatibility issue form. "It works" is a useful answer too. Reports go into the
  [compatibility list](docs/COMPATIBILITY.md).
- **Write in your language.** Simple checks many languages and detects them from your words. If
  it picks the wrong language, or misses mistakes in yours, open an issue with an example
  sentence.

## Getting started

Read [CLAUDE.md](CLAUDE.md) (the house rules) and [docs/PLAN.md](docs/PLAN.md) (the architecture and
what is in progress) first.

```bash
# Once: Harper for Apple platforms (needs rustup)
rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin x86_64-apple-darwin
scripts/build-harper-xcframework.sh
script/create_signing_identity.sh        # keeps the Mac's Accessibility permission across rebuilds

swift test                               # unit tests
script/build_and_run.sh --bundle         # the Mac app, in build/Simple.app
cd iOS && xcodegen                       # the iOS project (see iOS/README.md)
```

Before you open a pull request, run `scripts/ci.sh`. It runs what CI runs: lint, the privacy and
licence guards, the tests, and the Mac and iOS builds.

## Where things live

| | |
|---|---|
| Shared checks (spelling, rules, language detection, Apple Intelligence) | `Sources/SimpleCore` |
| Translation for the apps and the share extension | `Sources/SimpleTranslate`, `Packages/BergamotKit` |
| The Mac app | `Sources/Simple` (`MainView.swift` for the window, `SystemWritingAssistant.swift` for other apps) |
| The iOS app, keyboard and share extension | `iOS/App`, `iOS/Keyboard`, `iOS/Share`, `iOS/Shared` |
| Harper's C interface | `rust/harper-bridge`, `Sources/HarperKit` |

Good first contributions:

- **Phrase rules.** Add English rules to `styleRules` in `Sources/SimpleCore/WritingEngine.swift`,
  with a test in `Tests/SimpleTests/WritingEngineTests.swift`.
- **Language detection.** Short or mixed messages that land on the wrong language make good test
  cases for `Tests/SimpleTests/LanguageHysteresisTests.swift`.
- **App compatibility.** Reading, underlines and replacing text in other Mac apps live in
  `Sources/Simple/SystemWritingAssistant.swift`.

## Rules

- **Keep everything on the device.** Pull requests that send user text over the network won't be
  accepted. `scripts/guards.sh` flags the common networking APIs outside the translation model
  downloader (which asks first), but it is a text search, not proof, so reviewers check too.
- **Never read secure (password) fields.**
- **The keyboard stays small.** It never links WebKit or the translation engine.
- **Follow the UI rules in CLAUDE.md.** Use text styles only, semantic colours, radii of 8, 12 or 22,
  44 pt touch targets on iOS, and a VoiceOver label on every icon-only control. The job shapes and
  colours carry meaning: red circle for spelling, blue square for grammar, green triangle for style,
  yellow for translation, teal for privacy. Lint checks what it can. iOS screens also run Apple's
  accessibility audit (`scripts/ci.sh audit`).
- **Credit what you add.** A new dependency needs its licence in
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), and the guards check the Rust crates' licences.
- **Keep changes focused,** match the surrounding style, and add a test where it makes sense.
