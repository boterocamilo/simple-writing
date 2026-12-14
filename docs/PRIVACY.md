# Privacy: check it yourself

Simple's promise is that what you type stays on your device. Checking (spelling, grammar,
style, Apple Intelligence) never uses the network. You don't have to take that on trust: this page
shows how to watch it yourself, and where in the code it is enforced.

## The one exception: translation languages

Translation also runs on your device, with Bergamot. Each direction needs a model first, about
20–37 MB. Between two languages that are both not English, Simple goes through English and needs
two models (Danish → English and English → Spanish, say). The first time you translate between two
languages, Simple asks before downloading anything. If you agree, it downloads what's missing once:

- the list of models from `firefox.settings.services.mozilla.com` (Mozilla's Remote Settings);
- the model files from `firefox-settings-attachments.cdn.mozilla.net`. Simple checks each file's
  SHA-256 before using it.

Mozilla sees your IP address and which languages you downloaded. It never sees your text: the
translation itself runs in a web view that is blocked from loading anything off the device.
After the download, translation works offline. Settings lists the downloaded languages and
removes them.

If you never translate, Simple makes no network connection at all.

## Mac

Simple runs as one long-running process, `Simple`. Harper, the grammar checker, runs inside it.
While you translate, macOS also starts WebKit's helper processes for the translation engine's
hidden web view (`com.apple.WebKit.WebContent`, and others such as `com.apple.WebKit.Networking`).
A content rule blocks that page from every address except Simple's own engine files.

### Quick check in Terminal

With Simple running, type in any app, then run:

```sh
lsof -i -a -c Simple
```

`lsof -i` lists open network connections, and `-c` limits it to Simple. It prints nothing, which
means Simple has no network socket open. (`lsof` exits with status 1 when it finds nothing; that is
expected.) During a translation download you would see connections to the two Mozilla addresses
above, and only then.

`lsof` shows one moment. To watch over time, run `nettop -P -n` and keep typing: Simple does not
appear.

### With a firewall app

Install a network monitor such as [LuLu](https://objective-see.org/products/lulu.html) (free, open
source) or [Little Snitch](https://www.obdev.at/products/littlesnitch/), then use Simple normally,
including Rewrite. Simple asks to connect only when you agree to download a translation language.

### What you may see that isn't Simple

- **Apple Intelligence.** macOS downloads and updates the on-device model itself, from system
  processes, whether or not Simple is installed.
- **Spell checking.** Apple's spell checker runs in a local system service (`AppleSpell`). It works
  offline.
- **Updates.** Simple doesn't check for updates.

A build without the Harper framework (made with `SIMPLE_BUNDLE_HARPER=1` instead), or one started
with `SIMPLE_ENGINE=lsp`, runs Harper as a helper process, `harper-ls`, bundled in the app. It talks
to Simple over a pipe, never the network; check it with `lsof -i -a -c harper-ls`.

## iPhone and iPad

- **The keyboard** doesn't ask for **Full Access** (`RequestsOpenAccess` is `false` in
  [iOS/project.yml](../iOS/project.yml)). Without Full Access, iOS itself blocks a keyboard from the
  network. In **Settings › Apps › Simple › Keyboards** there is no **Allow Full Access** switch.
  The keyboard doesn't include the translation engine either. Apple describes the rule in
  [Configuring open access for a custom keyboard](https://developer.apple.com/documentation/uikit/keyboards_and_input/creating_a_custom_keyboard/configuring_open_access_for_a_custom_keyboard).
- **The app and the share extension** use the network only to download a translation language,
  after asking, exactly as on the Mac.

## Read the code

Simple is open source (MIT) and has no analytics. Two checks back the rules up:

- `scripts/guards.sh` runs on every CI build. It fails if common networking APIs (`URLSession`,
  `NWConnection` and the like) appear outside the model downloader
  (`Packages/BergamotKit/Sources/BergamotModels/LanguagePackManager.swift`) and the translator that
  only hands it its connection (`Sources/SimpleTranslate/SimpleTranslator.swift`). It also fails if:
  - a web address appears anywhere but the model catalogue and the licence texts;
  - the catalogue names any host but Mozilla's two;
  - a web view loads a page anywhere but the translation engine;
  - `iOS/project.yml` stops saying the keyboard needs no Full Access.

  It is a text search over the Swift code, so it catches the usual ways in, not every way; reviews
  still matter.
- A `BergamotKit` test shows, on macOS, that a request from the translation engine's page to a
  local server is blocked by the content rule, and that the same request gets through when the rule
  is off.

To check by hand, search the repository for `URLSession`.
