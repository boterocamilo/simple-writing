# Phase 1 walking skeleton

## Git state
- Branch `main` at upstream `d06a071` (Nogrammerly, "Merge pull request #37"). Remote `upstream` = https://github.com/gaurabh-pei/nogrammerly.git. No commits were made.
- Everything is uncommitted: renames and edits to tracked files, plus untracked `CLAUDE.md`, `THIRD_PARTY_NOTICES.md`, `scripts/`, `iOS/Idiomatic.xcodeproj/`, `docs/PLAN.md`, `docs/research/`, `design/`. `spikes/`, `build/` and `Vendor/harper-ls/bin/` are gitignored.
- No upstream path conflicted with our files.

## What changed
- Renamed `Sources/Nogrammerly` to `Sources/Idiomatic`, `Sources/NogrammerlyCore` to `Sources/IdiomaticCore`, `Tests/NogrammerlyTests` to `Tests/IdiomaticTests`, and `iOS/App/NogrammerlyApp.swift` to `IdiomaticApp.swift`. The module rename stayed green.
- `Package.swift`, `iOS/project.yml` (team `5C8PP9LUM2`, `PRODUCT_NAME: $(TARGET_NAME)` added because xcodegen 2.46 no longer emits it), plists, `script/*` and user-visible strings were switched to Idiomatic. The keyboard display name is "Idiomatic Keyboard".
- The old committed `iOS/Nogrammerly.xcodeproj` is deleted and replaced by the generated `iOS/Idiomatic.xcodeproj`.
- Bundle ids use the prefix `com.thebrowser` (the one in `Plain/project.yml`): app `com.thebrowser.idiomatic` (Mac and iOS), keyboard `com.thebrowser.idiomatic.keyboard`, UI tests `.uitests`.
- Colours: removed purple and indigo. The accent is `PlatformColor.idiomaticAccent` (#C93400), and the "delivery" category is now teal.
- `script/build_and_run.sh` outputs to `build/` and the env var is `IDIOMATIC_BUNDLE_HARPER=1`.
- New: `CLAUDE.md`, `scripts/lint.sh`, `THIRD_PARTY_NOTICES.md`. `LICENSE` keeps Gaurabh Chakraborty's copyright and adds Idiomatic contributors. `Vendor/harper-ls/NOTICE` is untouched.
- Deliberately left as upstream: README, CONTRIBUTING, `docs/COMPATIBILITY.md`, `docs/PRIVACY.md`, `.github/`, `windows/`, `Assets/` (including `Nogrammerly-icon.png`, so the app icon is still Nogrammerly's), and the `nogrammerly.dev` test strings.

## Results
- macOS build: OK. `build/Idiomatic.app`, ad-hoc signed (no "Idiomatic Local Signing" certificate exists), with harper-ls 3.2.0 bundled (tarball and binary sha256 verified). Not launched.
- iOS build: OK for the iPhone 17 Pro with automatic signing and team `5C8PP9LUM2`.
- iOS install and launch: OK. `com.thebrowser.idiomatic` is installed on the test iPhone and was launched. The keyboard appex is embedded.
- `swift test`: 91 tests in 14 suites passed. A first run failed 1 test because my rename also changed the `"nogrammerly"` literals in `SpellingRelaxTests`. They were restored.
- `scripts/lint.sh`: passes. Budgets: try! 2, ad-hoc corner radii 5, `.systemFont(ofSize:)` 36, `.white/.black` 4, force-unwrap proxy 21, `Image(systemName:)` 6, the rest 0.

## Build commands
See `CLAUDE.md` ("How to build").

## What you need to do
1. Mac: open `build/Idiomatic.app` and grant Accessibility in System Settings > Privacy & Security > Accessibility. Ad-hoc signing means you must re-grant it after each rebuild. Run `script/create_signing_identity.sh` (renamed to "Idiomatic Local Signing") once to avoid that.
2. iPhone: if the app will not open, trust the developer in Settings > General > VPN & Device Management. Then enable the keyboard in Settings > General > Keyboard > Keyboards > Add New Keyboard > Idiomatic Keyboard.

## Not done
- App Group `group.com.thebrowser.idiomatic`: upstream has no entitlements and nothing uses a shared container yet, so it was not added (it needs provisioning registration). Add it when the keyboard and app share a dictionary.
- Spikes and benchmarks folders were not touched. No CI changes, no README rewrite, no icon replacement.

## Renamed to Simple
Date: 2026-12-13. The product, modules and bundle ids moved from the code name Idiomatic to Simple. The repo folder on disk is still `Idiomatic`.

- Changed: `Package.swift` (targets `Simple`, `SimpleCore`, `SimpleTests`; no module name collision, so no `SimpleApp` fallback was needed for the Mac executable); folders `Sources/Simple`, `Sources/SimpleCore`, `Tests/SimpleTests`; `iOS/App/SimpleApp.swift`; `iOS/project.yml` (project `Simple`, targets `SimpleiOS`, `SimpleKeyboard`, `SimpleUITests`); plists; all user-visible strings and menu titles; `PlatformColor.simpleAccent`; env vars `SIMPLE_*`; `script/*`; `scripts/lint.sh` (no hits needed changes); `CLAUDE.md`; `THIRD_PARTY_NOTICES.md`; `LICENSE` contributors line; `docs/PLAN.md`; `.gitignore` and icon files `Assets/Simple.icns` / `Simple.iconset`; `.codex/environments/environment.toml`.
- Bundle ids: macOS `app.simplewrite.mac`, iOS `app.simplewrite.ios`, keyboard `app.simplewrite.ios.keyboard`, UI tests `app.simplewrite.ios.uitests`. Team `5C8PP9LUM2`, automatic signing. App Group `group.app.simplewrite` is only recorded in CLAUDE.md (no entitlements yet).
- Results: macOS build OK, `build/Simple.app` (ad-hoc signed, harper-ls bundled, not launched). iOS build OK with `-allowProvisioningUpdates`. `swift test`: 91 tests in 14 suites passed. `scripts/lint.sh`: passed, all at budget.
- Installed: "Simple" (`app.simplewrite.ios`, with the keyboard appex) on the test iPhone. Launch failed because the phone was locked; open it by hand. The old "Idiomatic" (`com.thebrowser.idiomatic`) is still on the phone for you to delete. Old `build/Idiomatic.app` and `build/ios-dd` were removed and regenerated.
- Remaining "idiomatic" hits: two comments in `MacWritingEngine.swift` that use the English word "idiomatic" as a spelling example in www.nogrammerly.dev; `docs/PLAN.md` line 3 (the rename note); the generated pbxproj folder reference to the repo folder `Idiomatic`; plus untouched `docs/research`, `docs/benchmarks`, `spikes`, `design`.
