#!/bin/bash
# Privacy and licence guards (docs/PLAN.md, "Privacy" and "Licences"). Run by scripts/ci.sh and CI.
#
# 1. Network: networking APIs appear only in the model downloader. Everything else in Simple
#    runs on the device, and this keeps it that way.
# 2. Web addresses: only Mozilla's model servers and the licence pages name one; only the
#    translation engine loads a page in a web view, and only its own bundled files.
# 3. Keyboard: no Full Access, so it cannot reach the network at all.
# 4. Notices: every component that ships is named, and its licence files exist.
# 5. Rust crates: every crate in Harper's build has a licence from the allowed list.
set -uo pipefail
cd "$(dirname "$0")/.."
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; shift; for line in "$@"; do echo "     $line"; done; fail=1; }

SWIFT_DIRS=(Sources iOS/App iOS/Keyboard iOS/Shared iOS/Share Packages/BergamotKit/Sources)
code() {   # code <pattern>: matches outside comments
  grep -rEn "$1" --include='*.swift' "${SWIFT_DIRS[@]}" 2>/dev/null | grep -vE '^[^:]*:[0-9]+: *(//|\*|///)' || true
}
outside() {   # outside <allowed-file>...: stdin lines whose file is not allowed
  local allowed=("$@")
  while IFS= read -r line; do
    local file="${line%%:*}" hit=1
    for a in "${allowed[@]}"; do [[ "$file" == "$a" ]] && hit=0; done
    [[ $hit == 1 ]] && echo "$line"
  done
}

echo "-- privacy ------------------------------------------------"
NET='URLSession|NWConnection|NWListener|NWBrowser|import Network|CFReadStream|CFWriteStream|CFSocket|SCNetworkReachability|getaddrinfo|URLSessionWebSocketTask'
hits=$(code "$NET" | outside \
  Packages/BergamotKit/Sources/BergamotModels/LanguagePackManager.swift \
  Sources/SimpleTranslate/SimpleTranslator.swift)
if [ -n "$hits" ]; then bad "networking APIs only in the model downloader" "$hits" "-> keep checking on the device; network use belongs in BergamotModels"
else ok "networking APIs only in the model downloader"; fi

hits=$(code '"[^"]*https?://' | outside \
  Packages/BergamotKit/Sources/BergamotModels/LanguagePack.swift \
  Packages/BergamotKit/Sources/BergamotLicenses/BergamotLicenses.swift \
  Sources/SimpleTranslate/SimpleLicences.swift)
# Multi-line licence text names URLs on lines without a quote; check those files are the only ones.
hits+=$(grep -rEn '^ *https?://' --include='*.swift' "${SWIFT_DIRS[@]}" 2>/dev/null | outside \
  Sources/SimpleTranslate/SimpleLicences.swift)
if [ -n "$hits" ]; then bad "web addresses only for models and licences" "$hits"
else ok "web addresses only for models and licences"; fi

# The model catalogue may name only Mozilla's two hosts.
hosts=$(grep -oE 'https?://[^/"]+' Packages/BergamotKit/Sources/BergamotModels/LanguagePack.swift | sed -E 's#https?://##' | sort -u \
  | grep -vxE 'firefox\.settings\.services\.mozilla\.com|firefox-settings-attachments\.cdn\.mozilla\.net' || true)
if [ -n "$hosts" ]; then bad "the model catalogue names only Mozilla's hosts" "$hosts"
else ok "the model catalogue names only Mozilla's hosts"; fi

hits=$(code '\.load\(URLRequest|loadRequest|loadHTMLString|loadFileURL|\.load\(_ *data' | outside \
  Packages/BergamotKit/Sources/BergamotEngine/BergamotEngineHost.swift)
if [ -n "$hits" ]; then bad "only the translation engine loads a web page" "$hits"
else ok "only the translation engine loads a web page"; fi

if grep -qE 'RequestsOpenAccess: false' iOS/project.yml && ! grep -qE 'RequestsOpenAccess: true' iOS/project.yml; then
  ok "keyboard asks for no Full Access"
else bad "keyboard asks for no Full Access" "iOS/project.yml must keep RequestsOpenAccess: false"; fi

echo ""
echo "-- licences -----------------------------------------------"
missing=()
for f in LICENSE THIRD_PARTY_NOTICES.md rust/vendor/LICENSE-harper Vendor/harper-ls/LICENSE Vendor/harper-ls/NOTICE \
         Packages/BergamotKit/Sources/BergamotLicenses/NOTICES.txt \
         Packages/BergamotKit/Sources/BergamotResources/engine/LICENSE-MPL-2.0.txt \
         Packages/BergamotKit/Sources/BergamotResources/engine/ATTRIBUTION.txt; do
  [ -s "$f" ] || missing+=("$f is missing or empty")
done
for name in Nogrammerly Harper "Bergamot Translator" Marian-NMT SentencePiece "Firefox Translations models" PCRE2; do
  grep -q "$name" THIRD_PARTY_NOTICES.md || missing+=("THIRD_PARTY_NOTICES.md does not name $name")
done
# Any remote Swift package must be named in the notices.
for resolved in $(find . -name Package.resolved -not -path './build/*' -not -path '*/.build/*' 2>/dev/null); do
  for location in $(grep -oE '"location" *: *"[^"]+"' "$resolved" | sed -E 's/.*"([^"]+)"$/\1/'); do
    package=$(basename "$location" .git)
    grep -qi "$package" THIRD_PARTY_NOTICES.md || missing+=("$resolved: $package is not in THIRD_PARTY_NOTICES.md")
  done
done
if [ ${#missing[@]} -gt 0 ]; then bad "notices present and complete" "${missing[@]}"
else ok "notices present and complete"; fi

# Licences allowed in Rust crates that ship in Harper (SPDX ids; expressions are split on OR/AND/WITH/"/").
ALLOWED="MIT Apache-2.0 Apache-2.0-with-LLVM-exception BSD-2-Clause BSD-3-Clause MPL-2.0 Unicode-3.0 Unicode-DFS-2016 Unlicense Zlib CC0-1.0 0BSD ISC BSL-1.0 LLVM-exception"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
if command -v cargo >/dev/null 2>&1; then
  # The crates really built into the app: normal and build dependencies for each Apple target,
  # as THIRD_PARTY_NOTICES.md counts them (not test-only crates, not other platforms').
  tree=""
  for triple in aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin x86_64-apple-darwin; do
    tree+=$(cd rust/harper-bridge && cargo tree --locked --offline --target "$triple" -e normal,build --prefix none --format '{p}|{l}' 2>/dev/null)$'\n'
  done
  report=$(printf '%s' "$tree" | sort -u | ALLOWED="$ALLOWED" python3 -c '
import os, re, sys
allowed = set(os.environ["ALLOWED"].split())

def ok(expr):
    # SPDX: OR means any one choice may be taken, AND needs every part, "A WITH exception" counts as A.
    tokens = re.findall(r"\(|\)|[^\s()]+", expr.replace("/", " OR "))
    pos = 0
    def peek():
        return tokens[pos] if pos < len(tokens) else None
    def atom():
        nonlocal pos
        if peek() == "(":
            pos += 1; value = disjunction(); pos += 1; return value
        name = tokens[pos]; pos += 1
        if peek() == "WITH": pos += 2
        return name in allowed
    def conjunction():
        nonlocal pos
        value = atom()
        while peek() == "AND":
            pos += 1; value = atom() and value
        return value
    def disjunction():
        nonlocal pos
        value = conjunction()
        while peek() == "OR":
            pos += 1; value = conjunction() or value
        return value
    return bool(tokens) and disjunction()

crates, problems = set(), []
for line in sys.stdin:
    line = line.strip()
    if "|" not in line: continue
    package, licence = line.split("|", 1)
    name_version = " ".join(package.split()[:2])
    if name_version in crates: continue
    crates.add(name_version)
    if not ok(licence.strip()): problems.append(name_version + ": " + (licence.strip() or "no licence field"))
print(len(crates)); print("\n".join(problems))
')
  count=$(echo "$report" | head -1); problems=$(echo "$report" | tail -n +2)
  if [ -z "$count" ] || [ "$count" = "0" ]; then
    bad "Rust crate licences on the allowed list" "cargo tree found no crates (offline, --locked): fetch them once with cargo fetch"
  elif [ -n "$problems" ]; then
    bad "Rust crate licences on the allowed list ($count crates)" "$problems" "-> add the licence to ALLOWED only after checking it, and to THIRD_PARTY_NOTICES.md"
  else
    ok "Rust crate licences on the allowed list ($count crates)"
  fi
else
  echo "skip Rust crate licences (no cargo)"
fi

# The bundled Rust notices must cover the crates built today (scripts/rust-notices.sh regenerates them).
NOTICES_FILE=Sources/SimpleTranslate/Resources/RustNotices.txt
if [ -n "${count:-}" ] && [ -s "$NOTICES_FILE" ]; then
  listed=$(grep -oE 'built from [0-9]+ Rust crates' "$NOTICES_FILE" | grep -oE '[0-9]+')
  if [ "$listed" = "$count" ]; then ok "Rust notices cover all $count crates"
  else bad "Rust notices cover the crates built" "RustNotices.txt lists $listed, the build has $count" "-> run scripts/rust-notices.sh"; fi
elif [ ! -s "$NOTICES_FILE" ]; then
  bad "Rust notices bundled" "$NOTICES_FILE is missing" "-> run scripts/rust-notices.sh"
fi

echo ""
if [ "$fail" -eq 0 ]; then echo "guards passed"; else echo "guards failed"; fi
exit $fail
