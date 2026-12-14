#!/bin/zsh
# Everything CI checks, runnable on a Mac before pushing. GitHub Actions (.github/workflows/ci.yml)
# runs the same stages.
#
#   scripts/ci.sh                 all stages
#   scripts/ci.sh lint guards     only those
#
# Stages:
#   lint     house UI rules and budgets (scripts/lint.sh)
#   guards   privacy and licence guards (scripts/guards.sh)
#   harper   build HarperBridge.xcframework from rust/ when it is missing (needs rustup)
#   test     unit tests: the package and BergamotKit
#   mac      the Mac app bundle (build/Simple.app); never launched
#   ios      the iOS app, keyboard and share extension, unsigned, plus BergamotKit as extension-safe
#   bench    the keystroke benchmark; reported, gated on the median only (shared machines are noisy)
#   audit    the accessibility audit of every iOS screen (light, dark, largest text). Not in the default
#            run: it needs a device or simulator, named by AUDIT_DESTINATION, for example
#            AUDIT_DESTINATION='id=<udid>' scripts/ci.sh audit   (a phone must stay unlocked)
setopt pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
LOGS="$ROOT/build/ci-logs"
mkdir -p "$LOGS"

ALL=(lint guards harper test mac ios bench)
STAGES=(${@:-$ALL})
typeset -A RESULT TIME

stage_lint()   { scripts/lint.sh; }
stage_guards() { scripts/guards.sh; }

stage_harper() {
  if [[ -d Vendor/HarperBridge/HarperBridge.xcframework && -z "${CI_REBUILD_HARPER:-}" ]]; then
    echo "HarperBridge.xcframework present; set CI_REBUILD_HARPER=1 to rebuild"
    return 0
  fi
  command -v cargo >/dev/null || { echo "cargo not found: install rustup and the four Apple targets (see the script)"; return 1; }
  scripts/build-harper-xcframework.sh
}

stage_test() {
  swift test && swift test --package-path Packages/BergamotKit
}

stage_mac() {
  script/build_and_run.sh --bundle && codesign --verify --deep --strict build/Simple.app \
    && [[ -d build/Simple.app/Contents/Resources/BergamotKit_BergamotResources.bundle ]]
}

stage_ios() {
  [[ -d Vendor/HarperBridge/HarperBridge.xcframework ]] || { echo "the keyboard needs HarperBridge.xcframework: run the harper stage"; return 1; }
  (cd iOS && xcodegen) || return 1
  local dd="$ROOT/build/ci-ios"
  xcodebuild -project iOS/Simple.xcodeproj -scheme SimpleiOS -configuration Debug \
    -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$dd" \
    CODE_SIGNING_ALLOWED=NO build || return 1
  local app="$dd/Build/Products/Debug-iphoneos/SimpleiOS.app"
  [[ -d "$app/PlugIns/SimpleKeyboard.appex" && -d "$app/PlugIns/SimpleShare.appex" ]] || { echo "an extension is missing from $app"; return 1; }
  # The keyboard must not carry the translation engine (WebKit, ~5 MB of WASM).
  if find "$app/PlugIns/SimpleKeyboard.appex" -name 'BergamotKit_*' | grep -q .; then echo "the keyboard embeds BergamotKit"; return 1; fi
  for scheme in BergamotModels BergamotEngine BergamotLicenses; do
    (cd Packages/BergamotKit && xcodebuild -scheme $scheme -sdk iphoneos -destination 'generic/platform=iOS' \
      -derivedDataPath "$ROOT/build/ci-bergamotkit" CODE_SIGNING_ALLOWED=NO APPLICATION_EXTENSION_API_ONLY=YES \
      OTHER_SWIFT_FLAGS='$(inherited) -application-extension' build) || return 1
  done
}

stage_audit() {
  [[ -n "${AUDIT_DESTINATION:-}" ]] || { echo "set AUDIT_DESTINATION, e.g. 'id=<device udid>' or 'platform=iOS Simulator,name=iPhone 17'"; return 1; }
  (cd iOS && xcodegen) || return 1
  rm -rf build/audit.xcresult
  # On a device the App Group needs the team's explicit profiles (iOS/README.md); a simulator signs as before.
  local signing=()
  if [[ "$AUDIT_DESTINATION" != *Simulator* ]] && ls "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/"*.mobileprovision >/dev/null 2>&1 \
     && grep -l "Simple iOS Development" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/"*.mobileprovision >/dev/null 2>&1; then
    signing=(SIMPLE_SIGN_STYLE=Manual SIMPLE_PROFILE_APP="Simple iOS Development" SIMPLE_PROFILE_SHARE="Simple Share Development"
             SIMPLE_PROFILE_KEYBOARD="Simple Keyboard Development")
  else
    signing=(-allowProvisioningUpdates)
  fi
  xcodebuild -project iOS/Simple.xcodeproj -scheme SimpleiOS -configuration Debug -destination "$AUDIT_DESTINATION" \
    -derivedDataPath "$ROOT/build/ci-audit" -resultBundlePath build/audit.xcresult \
    -only-testing:SimpleUITests/AccessibilityAuditTests "${signing[@]}" test
}

stage_bench() {
  SIMPLE_BENCH=1 swift test --filter keystrokeLatency | tee "$LOGS/bench.txt" | grep -E "local_harper_keystroke|Test run"
}

for stage in $STAGES; do
  if ! typeset -f "stage_$stage" >/dev/null; then echo "unknown stage: $stage (known: $ALL)"; exit 2; fi
  echo "\n==== $stage"
  start=$SECONDS
  if "stage_$stage" > "$LOGS/$stage.log" 2>&1; then RESULT[$stage]=ok; else RESULT[$stage]=FAILED; fi
  TIME[$stage]=$(( SECONDS - start ))
  # Show the tail on failure, and the useful summary lines on success.
  if [[ ${RESULT[$stage]} == ok ]]; then
    grep -E "^(ok|warn|skip|FAIL)|passed|Test run|BUILD SUCCEEDED|local_harper_keystroke|built " "$LOGS/$stage.log" | tail -12
  else
    grep -E "error:|FAIL|✘|failed" "$LOGS/$stage.log" | head -30
    echo "--- last lines of $LOGS/$stage.log"; tail -15 "$LOGS/$stage.log"
  fi
done

echo "\n==== summary"
failed=0
for stage in $STAGES; do
  printf "%-8s %-7s %4ss\n" $stage ${RESULT[$stage]} ${TIME[$stage]}
  [[ ${RESULT[$stage]} == ok ]] || failed=1
done
echo "logs: $LOGS"
exit $failed
