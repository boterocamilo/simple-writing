#!/bin/zsh
# Builds Simple for a connected iPhone with the team's explicit development profiles (they carry the
# App Group group.app.simplewrite), installs it and launches it. Usage: scripts/ios-device.sh <device-udid> (or set SIMPLE_DEVICE)
# The profiles are "Simple iOS/Share/Keyboard Development" (team 5C8PP9LUM2); without them, build with
# automatic signing as CLAUDE.md shows and the app keeps its models per target.
set -euo pipefail
cd "$(dirname "$0")/../iOS"
DEVICE=${1:-${SIMPLE_DEVICE:-}}
[[ -n "$DEVICE" ]] || { echo "usage: scripts/ios-device.sh <device-udid> (xcrun devicectl list devices)"; exit 2; }
xcodegen >/dev/null
xcodebuild -project Simple.xcodeproj -scheme SimpleiOS -configuration Debug -destination "id=$DEVICE" \
  -derivedDataPath ../build/ios-dd build \
  SIMPLE_SIGN_STYLE=Manual \
  SIMPLE_PROFILE_APP="Simple iOS Development" SIMPLE_PROFILE_SHARE="Simple Share Development" \
  SIMPLE_PROFILE_KEYBOARD="Simple Keyboard Development" | grep -E "error|BUILD (SUCCEEDED|FAILED)" | sort -u
APP=../build/ios-dd/Build/Products/Debug-iphoneos/SimpleiOS.app
xcrun devicectl device install app --device "$DEVICE" "$APP" | tail -1
xcrun devicectl device process launch --device "$DEVICE" app.simplewrite.ios | tail -1
