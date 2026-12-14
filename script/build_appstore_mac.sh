#!/usr/bin/env bash
# Mac App Store edition: sandboxed, no everywhere mode (compiled with SIMPLE_APP_STORE).
#
#   script/build_appstore_mac.sh
#       Builds the unsigned bundle at build/appstore/Simple.app and stops.
#   PROFILE=/path/Simple.provisionprofile SIGN_IDENTITY="Apple Distribution: ..." \
#   INSTALLER_IDENTITY="3rd Party Mac Developer Installer: ..." script/build_appstore_mac.sh
#       Also signs the app with the sandbox entitlements and builds dist/Simple-AppStore.pkg.
# BUILD_NUMBER overrides CFBundleVersion (default: date +%Y%m%d%H%M). Nothing is uploaded.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Simple"
BUNDLE_ID="app.simplewrite.mac.store"
VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$ROOT_DIR/script/build_and_run.sh" | head -n1)"
[[ -n "$VERSION" ]] || { echo "error: could not read VERSION from script/build_and_run.sh" >&2; exit 1; }
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
DIST_DIR="$ROOT_DIR/build/appstore"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_MACOS="$APP_BUNDLE/Contents/MacOS"
INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
ICON_FILE="$ROOT_DIR/Assets/Simple.icns"
ENTITLEMENTS="$ROOT_DIR/script/Simple-AppStore.entitlements"
SCRATCH="$ROOT_DIR/.build-appstore"   # separate from .build so the flag never mixes with the default build

SWIFT_ARGS=(--package-path "$ROOT_DIR" --scratch-path "$SCRATCH" -c release -Xswiftc -DSIMPLE_APP_STORE)
swift build "${SWIFT_ARGS[@]}"
BUILD_BINARY="$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)/$APP_NAME"
"$ROOT_DIR/script/create_icon.sh"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_BUNDLE/Contents/Resources"
cp "$BUILD_BINARY" "$APP_MACOS/$APP_NAME"
cp "$ICON_FILE" "$APP_BUNDLE/Contents/Resources/Simple.icns"
BIN_DIR="$(dirname "$BUILD_BINARY")"
for RESOURCE_BUNDLE in BergamotKit_BergamotResources BergamotKit_BergamotLicenses Simple_SimpleTranslate; do
  if [[ ! -d "$BIN_DIR/$RESOURCE_BUNDLE.bundle" ]]; then
    echo "error: $RESOURCE_BUNDLE.bundle is missing from $BIN_DIR" >&2
    exit 1
  fi
  cp -R "$BIN_DIR/$RESOURCE_BUNDLE.bundle" "$APP_BUNDLE/Contents/Resources/"
done
chmod +x "$APP_MACOS/$APP_NAME"
# Same Info.plist as build_and_run.sh, without NSAccessibilityUsageDescription.
cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>$APP_NAME</string><key>CFBundleIconFile</key><string>Simple.icns</string><key>CFBundleIdentifier</key><string>$BUNDLE_ID</string><key>CFBundleInfoDictionaryVersion</key><string>6.0</string><key>NSHighResolutionCapable</key><true/><key>CFBundleName</key><string>$APP_NAME</string><key>CFBundleDisplayName</key><string>$APP_NAME</string><key>CFBundleShortVersionString</key><string>$VERSION</string><key>CFBundleVersion</key><string>$BUILD_NUMBER</string><key>LSApplicationCategoryType</key><string>public.app-category.productivity</string><key>ITSAppUsesNonExemptEncryption</key><false/><key>NSHumanReadableCopyright</key><string>© 2026 Simple contributors. MIT licence.</string><key>CFBundlePackageType</key><string>APPL</string><key>LSMinimumSystemVersion</key><string>14.0</string><key>NSPrincipalClass</key><string>NSApplication</string></dict></plist>
PLIST
plutil -lint "$INFO_PLIST" >/dev/null

if [[ -z "${PROFILE:-}" || -z "${SIGN_IDENTITY:-}" || -z "${INSTALLER_IDENTITY:-}" ]]; then
  echo "Built the unsigned App Store bundle: $APP_BUNDLE (version $VERSION, build $BUILD_NUMBER)."
  echo "Not signed and no .pkg made: set PROFILE, SIGN_IDENTITY and INSTALLER_IDENTITY to sign and package."
  exit 0
fi
[[ -f "$PROFILE" ]] || { echo "error: PROFILE not found: $PROFILE" >&2; exit 1; }
cp "$PROFILE" "$APP_BUNDLE/Contents/embedded.provisionprofile"
# Everything in the bundle must be readable by everyone (App Store check 90255), whatever the source's mode.
chmod -R u+rwX,go+rX "$APP_BUNDLE"
# Nested code first (resource bundles, any helpers), then the app itself with the entitlements.
while IFS= read -r NESTED; do
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$NESTED"
done < <({ find "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Frameworks" "$APP_BUNDLE/Contents/Helpers" -maxdepth 1 \( -name "*.bundle" -o -name "*.dylib" -o -name "*.framework" -o -type f \) 2>/dev/null || true; } | grep -v "\.icns$" | sort)
codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --strict --verbose=2 "$APP_BUNDLE"
mkdir -p "$ROOT_DIR/dist"
PKG="$ROOT_DIR/dist/Simple-AppStore.pkg"
rm -f "$PKG"
productbuild --component "$APP_BUNDLE" /Applications --sign "$INSTALLER_IDENTITY" "$PKG"
echo "Signed package: $PKG (not uploaded)."
