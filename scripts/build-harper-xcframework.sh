#!/bin/zsh
# Builds Vendor/HarperBridge/HarperBridge.xcframework (ios-arm64, ios-arm64-simulator, macos arm64+x86_64)
# from rust/harper-bridge. The xcframework is gitignored; the header and modulemap in Vendor/HarperBridge/ are kept.
# Needs rustup with the four Apple targets:
#   rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin x86_64-apple-darwin
set -euo pipefail
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
export IPHONEOS_DEPLOYMENT_TARGET=17.0 MACOSX_DEPLOYMENT_TARGET=14.0
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CRATE="$ROOT/rust/harper-bridge"
OUT="$ROOT/Vendor/HarperBridge"
TARGET_DIR="$ROOT/build/harper-target"
STAGE="$ROOT/build/harper-stage"
TRIPLES=(aarch64-apple-darwin x86_64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim)

cd "$CRATE"
for T in $TRIPLES; do
  echo "== $T"
  CARGO_TARGET_DIR="$TARGET_DIR" cargo build --release --locked --target "$T"
done

rm -rf "$STAGE" "$OUT/HarperBridge.xcframework"
mkdir -p "$STAGE/mac"
lipo -create "$TARGET_DIR/aarch64-apple-darwin/release/libharper_bridge.a" \
             "$TARGET_DIR/x86_64-apple-darwin/release/libharper_bridge.a" -output "$STAGE/mac/libharper_bridge.a"
# Headers come from Vendor/HarperBridge (header + modulemap named CHarperBridge).
mkdir -p "$STAGE/headers" && cp "$OUT/harper_bridge.h" "$OUT/module.modulemap" "$STAGE/headers/"
xcodebuild -create-xcframework \
  -library "$STAGE/mac/libharper_bridge.a" -headers "$STAGE/headers" \
  -library "$TARGET_DIR/aarch64-apple-ios/release/libharper_bridge.a" -headers "$STAGE/headers" \
  -library "$TARGET_DIR/aarch64-apple-ios-sim/release/libharper_bridge.a" -headers "$STAGE/headers" \
  -output "$OUT/HarperBridge.xcframework"
echo "built $OUT/HarperBridge.xcframework"
