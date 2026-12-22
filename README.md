<p align="center"><img src="Assets/readme/simple-icon.png" width="128" alt="Simple's icon: a green triangle, a red circle and a blue square"></p>

<h1 align="center">Simple</h1>

<p align="center"><b>An open-source writing assistant for Mac and iPhone that runs entirely on your device.</b><br>
Spelling, grammar and style checks in any app, in the language you write, plus offline translation.<br>
No account, no telemetry, and your text never leaves your device.</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/iOS-26%2B-black?logo=apple" alt="iOS 26+">
  <img src="https://img.shields.io/badge/privacy-on--device-0a7c86" alt="On-device">
  <a href="https://github.com/boterocamilo/simple-writing/releases/latest"><img src="https://img.shields.io/github/v/release/boterocamilo/simple-writing?label=release" alt="Latest release"></a>
  <a href="https://github.com/boterocamilo/simple-writing/actions/workflows/ci.yml"><img src="https://github.com/boterocamilo/simple-writing/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-c93400" alt="MIT license"></a>
</p>

<p align="center"><img src="Assets/readme/simple-mac-write-light.png" width="820" alt="Simple on the Mac: a document with coloured underlines, and suggestion cards with a writing score on the right"></p>

Simple is a fork of [Nogrammerly](https://github.com/gaurabh-pei/nogrammerly) (MIT), rebuilt around
[Harper](https://github.com/Automattic/harper) for English, the system spell checkers and Apple
Intelligence for other languages, and [Bergamot](https://github.com/browsermt/bergamot-translator)
for translation.

## Install

| | |
| --- | --- |
| **Mac, full version** | Download `Simple-mac.zip` from the [latest release](https://github.com/boterocamilo/simple-writing/releases/latest). It is signed and notarized by Apple. Move Simple to Applications, open it, and allow it under System Settings › Privacy & Security › Accessibility so it can check text in other apps and your browser. |
| **Mac App Store** | *Simple Writing for Mac*, in App Review. The App Store requires a sandbox, which rules out checking text in other apps, so the store edition has Write and Translate only. Everywhere mode is in the full version above. |
| **iPhone and iPad** | *Simple Writing* on the App Store, in App Review. Until it is out, [build it from source](#build-from-source). |

Requires macOS 14 or iOS 26. The Apple Intelligence features need a device that supports them.

## What it does

Each kind of finding has a shape and a colour, everywhere in the app: a **red circle** for
spelling, a **blue square** for grammar, a **green triangle** for style, **two yellow circles**
for translation and a **teal half-disc** for privacy.

### On the Mac

- **Checks writing in other apps and your browser.** In Mail, Notes, Slack, Safari, Chrome and
  most other apps, Simple underlines issues as you type: a wave for spelling, a line for grammar,
  dots for style. Click an underlined word for a card with the fix; accept or ignore it and the
  card goes on to the next one. ⌘Z still works.
- **From the keyboard.** ⌥⌘↑ opens the first suggestion, then accepts it and goes on to the next.
  ⌥⌘↓ ignores it, ⌥⌘← and ⌥⌘→ move. The same keys work in Simple's own window, and Settings can
  change them to ⌃⌘ or turn them off.
- **A button you can move.** The round button by the field counts the suggestions. Click it to go
  through them, right-click it to rewrite or translate, and drag it wherever it is out of the way:
  Simple remembers its place in each app. The same menu pauses Simple for an hour or keeps it out
  of an app for good.
- **In your language.** Each text field gets its own language, detected from whole words.
  English goes through Harper. Other languages use macOS's dictionary in that language. The
  field's menu shows the language and lets you choose another.
- **A writing window.** Write, with suggestions as cards beside the document. Translate, with
  the text and its translation side by side, a ⇄ button to swap the languages, and recent
  directions such as Spanish → English one click away.
- **Fast.** Harper runs inside the app, so a keystroke in a 1,000-character field is checked in
  about 13 ms (debug build, M3).
- **Light, dark or automatic**, from Settings.

<p align="center"><img src="Assets/readme/simple-mac-card.png" width="344" alt="The suggestion card that opens when you click an underlined word in another app: a red Spelling label, 'recieve' struck through beside 'receive', the reason, Ignore, Add to Dictionary and a red Accept button, and arrows to the other suggestions"></p>

<p align="center"><img src="Assets/readme/simple-mac-translate-dark.png" width="400" alt="Translate in dark mode: a language bar with a swap button above two panes"> <img src="Assets/readme/simple-mac-settings-light.png" width="300" alt="Settings: Appearance, General, Everywhere, Apple Intelligence and Translation, with coloured icons"></p>

### On iPhone and iPad

- **The Simple keyboard.** Tap the issue count and the keys turn into a review: one card per
  issue, swiped sideways, with Accept, Ignore and the other spellings. The language label at the
  top shows the language it checks in; tap it to choose another. The keyboard asks for no Full
  Access, so iOS keeps it off the network.
- **The app.** Three tabs: **Write**, an editor with the same checks; **Translate**, in the
  manner of Apple's Translate, with the language bar, swap and recent directions; and
  **Settings**, with Light, Dark or Automatic, your languages, and keyboard setup.
- **Translate from any app.** Select text, choose **Share › Simple**, and copy the translation.

<p align="center"><img src="Assets/readme/simple-ios-write.png" width="250" alt="Simple on iPhone: the Write tab with Spanish text, a green style suggestion card with Accept and Ignore, and the Write, Translate and Settings tabs"> <img src="Assets/readme/simple-ios-translate.png" width="250" alt="The Translate tab: a language bar with Detect Language, a swap button and English, above a text box"> <img src="Assets/readme/simple-ios-settings.png" width="250" alt="Settings: Automatic, Light and Dark previews, Translation and Writing sections"></p>

### Checks

| | English | Other languages |
|---|---|---|
| Spelling | Harper, filtered by the system dictionary | The system dictionary in that language |
| Grammar and style | Harper and phrase rules | Apple Intelligence, where it supports the language |
| Proofreading in context | Apple Intelligence (optional) | Apple Intelligence |

Apple Intelligence needs macOS 26 or iOS 26 on a device that has it. Without it, spelling and
Harper's English checks still work. Simple tells Apple Intelligence the text's language and
drops any suggestion that would translate it instead of fixing it.

### Translation

Translation runs on the device with Bergamot (Mozilla's Marian-NMT models, compiled to
WebAssembly). It covers about 55 languages through English; translating *into* Chinese and
Japanese is not offered yet. The first time you translate between two languages, Simple asks
before it downloads the model from Mozilla (about 20–37 MB; two models when neither language is
English, since it goes through English). After that, it works offline.

## Privacy

Checking never leaves your device. The one network use is downloading a translation language,
and Simple asks first. Mozilla's servers then see your IP address and which languages you
downloaded, never your text. [docs/PRIVACY.md](docs/PRIVACY.md) explains how to check this
yourself.

The code helps keep it that way. `scripts/guards.sh` fails the build if common networking APIs
appear outside the model downloader (and the translator that hands it its connection), or if
the model catalogue names any host but Mozilla's two. It's a text check, not proof, so reviews
still matter. The translation engine's web view runs behind a rule that blocks every address
but its own files; a test shows a request from it to a local server is blocked, and succeeds
when the rule is off.

## Build from source

You need a Mac with Xcode 26 and [rustup](https://rustup.rs) (for Harper).

```bash
# Harper, once (and after changes under rust/)
rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin x86_64-apple-darwin
scripts/build-harper-xcframework.sh
```

```bash
# The Mac app: builds build/Simple.app
script/create_signing_identity.sh   # once: keeps the Accessibility permission across rebuilds
script/build_and_run.sh --bundle
```

Copy `build/Simple.app` to Applications and open it. The Setup window walks you through the
Accessibility permission, which Simple needs to read the field you're typing in.

```bash
# The iPhone app, keyboard and share extension
brew install xcodegen
cd iOS && xcodegen && open Simple.xcodeproj   # scheme SimpleiOS
```

Choose your team under **Signing & Capabilities** for the SimpleiOS, SimpleKeyboard and
SimpleShare targets, run on your iPhone, then turn the keyboard on in
**Settings › Apps › Simple › Keyboards**. [iOS/README.md](iOS/README.md) has more.
`script/create_ipa.sh` builds an unsigned `.ipa` to sideload with AltStore or Sideloadly.

| | Mac | iPhone and iPad |
|---|---|---|
| System | macOS 14 or later | iOS 26 or later |
| Apple Intelligence | macOS 26 or later, for proofreading in context and rewrites | For proofreading in context and rewrites |
| Permission | Accessibility | None |

## How it works

```mermaid
flowchart LR
    type(["You type"]) --> read["Read the field<br/>(Accessibility, or the keyboard)"]
    read --> lang["Detect the language<br/>whole words, your languages first"]
    lang --> fast["Instant checks<br/>spelling, Harper for English"]
    fast --> ai["Apple Intelligence<br/>in that language"]
    ai --> show["Underlines and cards"]
```

- **Reading.** On the Mac, an `AXObserver` re-checks a field on the next run-loop pass after it
  changes. On iPhone, the keyboard reads the message through the text proxy.
- **Checking in layers.** System spelling and phrase rules appear first, then Harper, then
  Apple Intelligence (about 1–2 s, cached per paragraph). Each layer shows its results as soon as
  they are ready.
- **Language.** `NLLanguageRecognizer` runs on whole words. Its guesses are ranked with your
  languages first, then widely used ones, then languages the device can check. A short message
  can still switch language, and you can always choose one yourself.
- **Translation.** BergamotKit (`Packages/BergamotKit`) hosts the WebAssembly engine in a hidden
  web view and tears it down after 20 seconds idle, which frees about 350 MB.

The pieces: `SimpleCore` (shared checks), `SimpleTranslate` (translation for the apps and the
share extension; the keyboard never links it), `HarperKit` (Harper through a C interface, built
from `rust/`), `BergamotKit`, the Mac app in `Sources/Simple`, and the iOS app, keyboard and
share extension in `iOS/`. [docs/PLAN.md](docs/PLAN.md) has the architecture and the progress.

## Develop

```bash
swift test                                     # unit tests
swift test --package-path Packages/BergamotKit # translation engine
scripts/lint.sh                                # house UI rules (CLAUDE.md)
scripts/guards.sh                              # privacy and licences
scripts/ci.sh                                  # everything CI runs
```

`AUDIT_DESTINATION='id=<device udid>' scripts/ci.sh audit` runs Apple's accessibility audit on
every iOS screen, in light, dark and the largest text size.
`SIMPLE_SCREENSHOTS=1 swift test --filter ScreenshotTests` draws the Mac window to `build/screenshots`.
See [CONTRIBUTING.md](CONTRIBUTING.md).

## Built with open source

Simple stands on these projects. Thank you to everyone who builds and maintains them.

| Project | What Simple uses it for | Licence |
| --- | --- | --- |
| [Nogrammerly](https://github.com/gaurabh-pei/nogrammerly) by Gaurabh Chakraborty | The app Simple was forked from: everywhere mode, the underline overlay and the first Mac app | MIT |
| [Harper](https://github.com/Automattic/harper) by Automattic | English grammar, spelling and style, running inside the app | Apache-2.0 |
| [Bergamot Translator](https://github.com/browsermt/bergamot-translator) (the Bergamot project and Mozilla) | The on-device translation engine, compiled to WebAssembly | MPL-2.0 |
| [Firefox Translations models](https://github.com/mozilla/firefox-translations-models) by Mozilla | The translation models, downloaded only when you ask | MPL-2.0 |
| [Marian NMT](https://github.com/marian-nmt/marian), [intgemm](https://github.com/kpu/intgemm), [SentencePiece](https://github.com/google/sentencepiece) and the other libraries compiled into Bergamot | Inside the translation engine | MIT, Apache-2.0 and others |
| 221 Rust crates ([list](Sources/SimpleTranslate/Resources/RustNotices.txt)) | The libraries Harper is built from | MIT, Apache-2.0 and others |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen) | Generates the iOS Xcode project (build tool, not shipped) | MIT |

Apple's frameworks (Accessibility, the system spell checkers, Foundation Models for Apple
Intelligence, WebKit, SwiftUI) do the rest.

## Licences

Simple is MIT-licensed. It includes Harper (Apache-2.0), the Bergamot translation engine
(MPL-2.0) with the libraries compiled into it, and code from Nogrammerly (MIT).
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) lists them all, and both apps show the full
notices under **Open-Source Licences**.
