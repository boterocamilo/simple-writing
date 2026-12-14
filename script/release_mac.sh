#!/bin/zsh
# Builds Simple.app for distribution outside the Mac App Store: Developer ID signature, hardened runtime,
# notarized by Apple and stapled, so Gatekeeper opens it on any Mac without warnings.
#
#   script/release_mac.sh            -> dist/Simple-mac.zip and dist/Simple.app
#
# Needs, once per Mac: the "Developer ID Application" certificate with its private key in the login
# keychain, and a notarytool profile saved as "simple-notary" (xcrun notarytool store-credentials
# simple-notary --key <AuthKey_….p8> --key-id <id> --issuer <issuer>). Neither is in the repository.
set -euo pipefail
cd "$(dirname "$0")/.."
IDENTITY=${SIMPLE_DEVELOPER_ID:-$(security find-identity -v -p codesigning | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"')}
[[ -n "$IDENTITY" ]] || { echo "no Developer ID Application identity in the keychain"; exit 1; }
PROFILE=${SIMPLE_NOTARY_PROFILE:-simple-notary}

script/build_and_run.sh --bundle >/dev/null
APP=build/Simple.app
# Inside out: helpers and frameworks first, then the app, each with the hardened runtime and a timestamp.
find "$APP/Contents" \( -name "*.dylib" -o -name "*.framework" -o -path "*/Helpers/*" -type f -perm -u+x \) -print0 2>/dev/null |
  xargs -0 -I{} codesign --force --options runtime --timestamp --sign "$IDENTITY" {} 2>/dev/null || true
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"

mkdir -p dist
rm -rf dist/Simple.app dist/Simple-mac.zip
ditto -c -k --keepParent "$APP" dist/Simple-notarize.zip
xcrun notarytool submit dist/Simple-notarize.zip --keychain-profile "$PROFILE" --wait | tee dist/notarize.log
grep -q "status: Accepted" dist/notarize.log || { echo "notarization was not accepted; see: xcrun notarytool log <id> --keychain-profile $PROFILE"; exit 1; }
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"
ditto "$APP" dist/Simple.app
ditto -c -k --keepParent dist/Simple.app dist/Simple-mac.zip
rm dist/Simple-notarize.zip
echo "dist/Simple-mac.zip: signed by $IDENTITY, notarized and stapled"
