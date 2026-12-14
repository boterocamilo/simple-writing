# Simple for iPhone and iPad

Three parts, sharing the checks in `SimpleCore` and the translation in `SimpleTranslate` (root
Swift package) with the Mac app:

- **The app.** Tabs: **Write** (an editor with the checks, Rewrite and a Translate sheet),
  **Translate** (language bar with swap, recent directions, Copy, Share and Translate Back) and
  **Settings** (Light, Dark or Automatic; translation languages; keyboard setup; licences).
- **The Simple keyboard.** It opens straight into a review: one card per issue, swiped sideways,
  with the language it checks in shown at the top (tap it to choose another). It asks for no Full
  Access, so iOS keeps it off the network, and it never links WebKit or the translation engine.
- **The share extension.** Share text to **Simple** from any app to translate it.

Requires iOS 26 (see docs/PLAN.md, decision 1, for why it is not 18.4). Apple Intelligence adds proofreading in context and rewrites; spelling and
Harper's English checks work without it. A keyboard sees only the text around the cursor, but
**Check all** reads the whole message by moving the cursor and putting it back.

## Build

```sh
brew install xcodegen                    # once
../scripts/build-harper-xcframework.sh   # once: the keyboard links Harper (needs rustup)
xcodegen                                 # regenerates Simple.xcodeproj from project.yml
open Simple.xcodeproj                    # scheme: SimpleiOS
```

To run on an iPhone, choose your team under **Signing & Capabilities** for the SimpleiOS,
SimpleKeyboard and SimpleShare targets. Then turn the keyboard on in
**Settings › Apps › Simple › Keyboards**.

`project.yml` has an App Group entitlement commented out. It lets the app and the share
extension share downloaded translation languages, and needs an Apple account signed in to Xcode
(the wildcard team profile can't carry it). Without it, each keeps its own downloads.

## Unsigned IPA

`../script/create_ipa.sh` builds `dist/Simple-iOS-unsigned.ipa` with code signing off, for AltStore
or Sideloadly to sign with your Apple ID.

## Test

Apple's accessibility audit, on every screen in light, dark and the largest text size, on a device
(keep it unlocked) or a simulator:

```sh
AUDIT_DESTINATION='id=<device udid>' ../scripts/ci.sh audit
```

The keyboard UI test types a typo with the Simple keys and taps the fix. Enable the keyboard on the
simulator first:

```sh
xcrun simctl spawn booted defaults write .GlobalPreferences AppleKeyboards -array \
  app.simplewrite.ios.keyboard "en_US@sw=QWERTY;hw=Automatic"
# then restart the simulator
xcodebuild -project Simple.xcodeproj -scheme SimpleiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SimpleUITests/KeyboardUITests test
```

## Signing on a device, with the App Group

The App Group `group.app.simplewrite` is on: the app and the share extension share translation models and
the target language. The team has explicit App IDs (`app.simplewrite.ios`, `.share`, `.keyboard`) and
development profiles named "Simple iOS Development", "Simple Share Development" and "Simple Keyboard
Development" that carry it. `scripts/ios-device.sh [udid]` builds with those profiles (manual signing for the
three targets only), installs and launches. Automatic signing still works for a contributor's own team, but
then needs their own App Group, or the entitlement removed from `iOS/project.yml`.

The team's App Store Connect API key lives in `~/.appstoreconnect/private_keys/` (never in the repo). Profiles
can be renewed through the App Store Connect API with it; a new device has to be added to the profiles first.
