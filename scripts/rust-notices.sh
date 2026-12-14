#!/bin/zsh
# Regenerates Sources/SimpleTranslate/Resources/RustNotices.txt. Run after changing rust/ dependencies.
set -euo pipefail
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
cd "$(dirname "$0")/.."
(cd rust/harper-bridge && cargo fetch --locked >/dev/null)
/usr/bin/python3 scripts/rust-notices.py
