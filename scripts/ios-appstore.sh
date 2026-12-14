#!/bin/zsh
# Archives the iOS app (with its keyboard and share extension) and exports an App Store IPA, signed with
# the team's "Simple … App Store" profiles. Upload with:
#   xcrun altool --upload-app -f dist/ios/SimpleiOS.ipa -t ios --apiKey <key id> --apiIssuer <issuer id>
# (altool finds the key in ~/.appstoreconnect/private_keys). BUILD_NUMBER defaults to a timestamp.
set -euo pipefail
cd "$(dirname "$0")/../iOS"
BUILD=${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}
xcodegen >/dev/null
rm -rf ../build/SimpleiOS.xcarchive ../dist/ios
# Archived with the development profiles (as scripts/ios-device.sh); the export re-signs for the App Store.
xcodebuild -project Simple.xcodeproj -scheme SimpleiOS -configuration Release -destination 'generic/platform=iOS' \
  -archivePath ../build/SimpleiOS.xcarchive archive CURRENT_PROJECT_VERSION="$BUILD" \
  SIMPLE_SIGN_STYLE=Manual SIMPLE_PROFILE_APP="Simple iOS Development" SIMPLE_PROFILE_SHARE="Simple Share Development" \
  SIMPLE_PROFILE_KEYBOARD="Simple Keyboard Development" | grep -E "error|ARCHIVE (SUCCEEDED|FAILED)" | sort -u
xcodebuild -exportArchive -archivePath ../build/SimpleiOS.xcarchive -exportOptionsPlist ExportOptions-AppStore.plist \
  -exportPath ../dist/ios | grep -E "error|EXPORT (SUCCEEDED|FAILED)" | sort -u
echo "build $BUILD -> dist/ios/$(ls ../dist/ios | grep ipa)"
