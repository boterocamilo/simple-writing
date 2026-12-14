# Simple

An on-device writing assistant for macOS and iOS. It is a fork of Nogrammerly (MIT, upstream commit `d06a071`) that is being restructured as described in `docs/PLAN.md`. Read that file first.

## UI rules

`scripts/lint.sh` enforces what a grep can. It has hard rules (any hit fails) and budgets that may only fall.

- Text styles only: `.title3 .headline .body .callout .footnote .caption`, or `preferredFont(forTextStyle:)` in AppKit and UIKit. No fixed font sizes in new code.
- No `.white` or `.black` with `.opacity(...)` for chrome. Use semantic colours and materials (`.separator`, `.fill.tertiary`, `.label`).
- Corner radii are 8 (control), 12 (card) or 22 (sheet), or `Capsule()`. No other numbers.
- Spacing is 4, 8, 12, 16 or 24.
- No `try!` and no force unwraps outside tests.
- Every icon-only button needs `.accessibilityLabel`.
- Animations respect Reduce Motion. Gate them on `accessibilityReduceMotion`.
- No work in `body`. Long work runs off `@MainActor`.

### iOS addendum

- 44 pt minimum touch targets.
- Dynamic Type everywhere, checked at the largest size.
- No `UIApplication.shared` in extensions.
- No Metal and no continuous animation in the keyboard.
- Glass sits behind `#available(iOS 26, *)` with a material fallback.

### Visual language

- Plain geometric shapes with no characters or faces. Each job has a shape and a system colour:
  - Spelling: red circle.
  - Grammar: blue square.
  - Style: green triangle.
  - Translation: yellow overlapping circles.
  - Privacy: teal half-disc.
- The app accent is deep orange `#C93400` (`PlatformColor.simpleAccent` in SimpleCore). The app mark is a circle, a square and a triangle.
- No purple and no indigo. Buttons take their job's colour. Flat fills, with no shadow edges or stripe borders.
- Shapes are SwiftUI `Shape`s. No image files and no SF Symbols as brand marks.
- The canvas page "Shapes (v4)" is the reference.

## How to build

```sh
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"   # only when cargo is needed

swift test                                    # unit tests (Swift Testing)
scripts/lint.sh                               # house rules and budgets
scripts/guards.sh                             # privacy (network only in the model downloader) and licences
scripts/ci.sh                                 # every CI stage: lint guards harper test mac ios bench (or name some)
swift test --package-path Packages/BergamotKit # translation engine (en→de tests need models; see its README)

# macOS app -> build/Simple.app (Harper linked in process when Vendor/HarperBridge/HarperBridge.xcframework exists;
# build it with scripts/build-harper-xcframework.sh. Without it, SIMPLE_BUNDLE_HARPER=1 bundles the harper-ls fallback)
script/build_and_run.sh --bundle

# iOS app and keyboard (team 5C8PP9LUM2, automatic signing)
cd iOS && xcodegen
xcodebuild -project Simple.xcodeproj -scheme SimpleiOS -configuration Debug \
  -destination 'id=<device udid>' -derivedDataPath ../build/ios-dd -allowProvisioningUpdates build
xcrun devicectl device install app --device <udid> ../build/ios-dd/Build/Products/Debug-iphoneos/SimpleiOS.app
xcrun devicectl device process launch --device <udid> app.simplewrite.ios
```

Bundle ids: macOS app `app.simplewrite.mac`, iOS app `app.simplewrite.ios`, keyboard `app.simplewrite.ios.keyboard`, share extension `app.simplewrite.ios.share`. App Group `group.app.simplewrite` (shares translation models between the app and the share extension) is commented out in `iOS/project.yml` until an Apple account is signed in to Xcode; without it each target keeps its own models.

Translation lives in `SimpleTranslate` (Mac app, iOS app, share extension). The keyboard never links it or WebKit; lint enforces this.

Never launch the Mac app from automation: it needs the user's Accessibility grant. `spikes/` is throwaway and untracked.
