#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-run}"
APP_NAME="Simple"
VERSION="0.1.0"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
BUNDLE_ID="app.simplewrite.mac"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/build"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_MACOS="$APP_BUNDLE/Contents/MacOS"
INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
ICON_FILE="$ROOT_DIR/Assets/Simple.icns"
# Only modes that launch the app replace a running copy; --bundle (CI, scripts/ci.sh) leaves it alone.
if [[ "$MODE" != "--bundle" && "$MODE" != "bundle" ]]; then pkill -x "$APP_NAME" >/dev/null 2>&1 || true; fi
swift build --package-path "$ROOT_DIR"
BUILD_BINARY="$(swift build --package-path "$ROOT_DIR" --show-bin-path)/$APP_NAME"
"$ROOT_DIR/script/create_icon.sh"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_BUNDLE/Contents/Resources"
cp "$BUILD_BINARY" "$APP_MACOS/$APP_NAME"
cp "$ICON_FILE" "$APP_BUNDLE/Contents/Resources/Simple.icns"
# BergamotKit's resources (the translation engine and its licence notices). Bundle.module looks for them in
# Contents/Resources and stops the app if they are missing, so a bundle without them must not be built.
BIN_DIR="$(dirname "$BUILD_BINARY")"
for RESOURCE_BUNDLE in BergamotKit_BergamotResources BergamotKit_BergamotLicenses Simple_SimpleTranslate; do
  if [[ ! -d "$BIN_DIR/$RESOURCE_BUNDLE.bundle" ]]; then
    echo "error: $RESOURCE_BUNDLE.bundle is missing from $BIN_DIR" >&2
    exit 1
  fi
  cp -R "$BIN_DIR/$RESOURCE_BUNDLE.bundle" "$APP_BUNDLE/Contents/Resources/"
done
chmod +x "$APP_MACOS/$APP_NAME"
# Opt-in: SIMPLE_BUNDLE_HARPER=1 bundles the pinned harper-ls (Apache-2.0) as Contents/Helpers/harper-ls,
# which makes Harper the default checker. Without it the app is built exactly as before (Apple checker).
if [[ "${SIMPLE_BUNDLE_HARPER:-0}" == "1" ]]; then
  "$ROOT_DIR/script/fetch_harper_ls.sh"
  mkdir -p "$APP_BUNDLE/Contents/Helpers" "$APP_BUNDLE/Contents/Resources/Harper"
  cp "$ROOT_DIR/Vendor/harper-ls/bin/harper-ls" "$APP_BUNDLE/Contents/Helpers/harper-ls"
  cp "$ROOT_DIR/Vendor/harper-ls/LICENSE" "$ROOT_DIR/Vendor/harper-ls/NOTICE" "$APP_BUNDLE/Contents/Resources/Harper/"
fi
cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>$APP_NAME</string><key>CFBundleIconFile</key><string>Simple.icns</string><key>CFBundleIdentifier</key><string>$BUNDLE_ID</string><key>CFBundleName</key><string>$APP_NAME</string><key>CFBundleDisplayName</key><string>$APP_NAME</string><key>CFBundleShortVersionString</key><string>$VERSION</string><key>CFBundleVersion</key><string>$BUILD_NUMBER</string><key>LSApplicationCategoryType</key><string>public.app-category.productivity</string><key>NSHumanReadableCopyright</key><string>Writing checks run entirely on this Mac.</string><key>CFBundlePackageType</key><string>APPL</string><key>LSMinimumSystemVersion</key><string>14.0</string><key>NSAccessibilityUsageDescription</key><string>Simple uses Accessibility only to identify and improve text in the field you are actively writing in.</string><key>NSPrincipalClass</key><string>NSApplication</string></dict></plist>
PLIST
# Sign with a stable identity so macOS keeps the Accessibility permission across rebuilds.
# Run script/create_signing_identity.sh once to create it; ad-hoc signing works but loses the permission on every build.
SIGNING_IDENTITY="Simple Local Signing"
if security find-certificate -c "$SIGNING_IDENTITY" >/dev/null 2>&1; then
  SIGN_AS="$SIGNING_IDENTITY"
else
  echo "warning: \"$SIGNING_IDENTITY\" not found; signing ad-hoc (Accessibility must be re-granted after each build). Run script/create_signing_identity.sh." >&2
  SIGN_AS="-"
fi
# A loose executable in Contents/Helpers is not picked up by --deep; sign it first.
[[ -f "$APP_BUNDLE/Contents/Helpers/harper-ls" ]] && codesign --force --sign "$SIGN_AS" "$APP_BUNDLE/Contents/Helpers/harper-ls"
codesign --force --deep --sign "$SIGN_AS" "$APP_BUNDLE"

case "$MODE" in
  run) /usr/bin/open -n "$APP_BUNDLE" ;;
  --bundle|bundle) ;;
  --debug|debug) lldb -- "$APP_MACOS/$APP_NAME" ;;
  --logs|logs) /usr/bin/open -n "$APP_BUNDLE"; /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\"" ;;
  --telemetry|telemetry) /usr/bin/open -n "$APP_BUNDLE"; /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\"" ;;
  --verify|verify) /usr/bin/open -n "$APP_BUNDLE"; sleep 1; pgrep -x "$APP_NAME" >/dev/null ;;
  *) echo "usage: $0 [run|--bundle|--debug|--logs|--telemetry|--verify]" >&2; exit 2 ;;
esac
