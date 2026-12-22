#!/bin/bash
# House style rules from CLAUDE.md, enforced here and in CI. No external tools:
# every rule is a grep over the source folders, so it runs anywhere in under a second.
#
# A rule that is not yet at zero carries a BUDGET: the current count in the forked
# Nogrammerly code. The budget may only ever go down. Lower it in the same commit that
# removes the last offender. When a budget reaches 0, move the rule to the hard list.
set -uo pipefail
cd "$(dirname "$0")/.."

SRC=(Sources iOS/App iOS/Keyboard iOS/Shared iOS/Share)
fail=0

# Matches, excluding comment lines: a rule that fires on the doc comment explaining
# why the rule exists is noise, not signal.
scan() {                       # scan <pattern>
  grep -rEn "$1" --include='*.swift' "${SRC[@]}" 2>/dev/null \
    | grep -vE '^[^:]*:[0-9]+: *(//|\*|///)' || true
}

hard() {                       # hard <name> <pattern> <fix>
  local name="$1" pattern="$2" fix="$3" hits
  hits=$(scan "$pattern")
  if [ -n "$hits" ]; then
    echo "FAIL $name"
    echo "$hits" | sed 's/^/     /'
    echo "   -> $fix"
    fail=1
  else
    echo "ok   $name"
  fi
}

budget() {                     # budget <name> <pattern> <budget> <fix>
  local name="$1" pattern="$2" max="$3" fix="$4" n
  n=$(scan "$pattern" | wc -l | tr -d ' ')
  if [ "$n" -gt "$max" ]; then
    echo "FAIL $name: $n (budget $max), new offenders added"
    scan "$pattern" | head -20 | sed 's/^/     /'
    echo "   -> $fix"
    fail=1
  elif [ "$n" -lt "$max" ]; then
    echo "warn $name: $n (budget $max), lower the budget in scripts/lint.sh"
    [ "$n" -eq 0 ] && echo "   -> at zero: promote this rule to hard()"
  else
    echo "ok   $name: $n (at budget)"
  fi
}

echo "-- hard rules ---------------------------------------------"
hard "no .white/.black opacity chrome" \
     '\.(white|black)\.opacity\(' \
     "use semantic colours: .separator, .fill.tertiary, the system materials"
hard "no purple or indigo anywhere" \
     '[Pp]urple|[Ii]ndigo' \
     "use the job colours and the deep orange accent from CLAUDE.md"
# Keyboard-only rules scan iOS/Keyboard, since the iOS app may use UIApplication.shared.
KBD=$(grep -rEn 'UIApplication\.shared' --include='*.swift' iOS/Keyboard 2>/dev/null | grep -vE '^[^:]*:[0-9]+: *(//|\*|///)' || true)
if [ -n "$KBD" ]; then echo "FAIL no UIApplication.shared in the keyboard extension"; echo "$KBD" | sed 's/^/     /'; fail=1
else echo "ok   no UIApplication.shared in the keyboard extension"; fi
# BergamotKit is linked by extensions: it may never touch UIApplication.shared, and
# BergamotModels (which the keyboard may link) may never import WebKit.
PKG=$(grep -rEn 'UIApplication\.shared' --include='*.swift' Packages/*/Sources 2>/dev/null | grep -vE '^[^:]*:[0-9]+: *(//|\*|///)' || true)
if [ -n "$PKG" ]; then echo "FAIL no UIApplication.shared in packages (extensions link them)"; echo "$PKG" | sed 's/^/     /'; fail=1
else echo "ok   no UIApplication.shared in packages"; fi
PKG=$(grep -rEn '^ *(@_exported +)?import +WebKit' --include='*.swift' Packages/BergamotKit/Sources/BergamotModels 2>/dev/null || true)
if [ -n "$PKG" ]; then echo "FAIL BergamotModels stays free of WebKit (the keyboard may link it)"; echo "$PKG" | sed 's/^/     /'; fail=1
else echo "ok   BergamotModels has no WebKit"; fi
# The keyboard never links translation: it needs WebKit, which the keyboard's memory can't afford.
KBD=$(grep -rEn '^ *import +(WebKit|SimpleTranslate|BergamotEngine)' --include='*.swift' iOS/Keyboard 2>/dev/null || true)
if [ -n "$KBD" ]; then echo "FAIL no WebKit or translation in the keyboard"; echo "$KBD" | sed 's/^/     /'; fail=1
else echo "ok   no WebKit or translation in the keyboard"; fi
KBD=$(grep -rEn 'UIApplication\.shared' --include='*.swift' iOS/Share 2>/dev/null | grep -vE '^[^:]*:[0-9]+: *(//|\*|///)' || true)
if [ -n "$KBD" ]; then echo "FAIL no UIApplication.shared in the share extension"; echo "$KBD" | sed 's/^/     /'; fail=1
else echo "ok   no UIApplication.shared in the share extension"; fi
KBD=$(grep -rEn 'import Metal|MTKView|CAMetalLayer' --include='*.swift' iOS/Keyboard 2>/dev/null || true)
if [ -n "$KBD" ]; then echo "FAIL no Metal in the keyboard"; echo "$KBD" | sed 's/^/     /'; fail=1
else echo "ok   no Metal in the keyboard"; fi

echo ""
echo "-- budgeted rules (ratchet down, never up) ----------------"
# The forked code predates these rules. Each budget is its current count.
budget "no try! outside tests" \
       'try!' 2 \
       "handle the error, or precompile the value in a tested initializer"
budget "no ad-hoc corner radii" \
       'cornerRadius *[=:] *[0-9]+' 2 \
       "use radius 8 (control), 12 (card), 22 (sheet) or Capsule()"
budget "no .font(.system(size:))" \
       '\.system\(size:' 0 \
       "use a text style: .title3 .headline .body .callout .footnote .caption"
budget "SwiftUI text styles outside the allowed list (.title3 .headline .body .callout .footnote .caption)" \
       '\.font\(\.(largeTitle|title|title2|subheadline|caption2)\b' 0 \
       "use .title3 .headline .body .callout .footnote or .caption"
budget "fixed AppKit/UIKit font sizes (.systemFont(ofSize:))" \
       '\.systemFont\(ofSize:' 5 \
       "use preferredFont(forTextStyle:) so text follows Dynamic Type"
budget ".white/.black literal colours" \
       '\.(white|black)\b' 2 \
       "use semantic colours: .label, .secondaryLabel, .separator"
budget "force unwraps (proxy: identifier followed by !)" \
       '[]A-Za-z_)]!([^=]|$)' 16 \
       "use guard let / if let; force unwraps are allowed in tests only"
# A proxy for icon-only buttons without a VoiceOver label: an SF Symbol with no accessibilityLabel,
# accessibilityHidden or isAccessibilityElement on its own line or the 8 lines after it. (The old
# proxy counted every symbol, labelled or decorative alike, so it pushed against using icons at all.)
unlabelled_icons() {
  for dir in "${SRC[@]}"; do
    find "$dir" -name '*.swift' 2>/dev/null | while IFS= read -r file; do
      awk -v f="$file" '
        { line[NR] = $0 }
        END {
          for (i = 1; i <= NR; i++) {
            if (line[i] !~ /Image\(systemName:/ || line[i] ~ /^ *(\/\/|\*)/) continue
            ok = 0
            for (j = i; j <= i + 8 && j <= NR; j++)
              if (line[j] ~ /accessibilityLabel|accessibilityHidden|isAccessibilityElement/) { ok = 1; break }
            if (!ok) print f ":" i ":" line[i]
          }
        }' "$file"
    done
  done
}
n=$(unlabelled_icons | wc -l | tr -d ' ')
ICON_BUDGET=0
if [ "$n" -gt "$ICON_BUDGET" ]; then
  echo "FAIL SF Symbols with no VoiceOver label nearby: $n (budget $ICON_BUDGET), new offenders added"
  unlabelled_icons | head -20 | sed 's/^/     /'
  echo "   -> add .accessibilityLabel to the button, or .accessibilityHidden(true) to a decorative symbol"
  fail=1
elif [ "$n" -lt "$ICON_BUDGET" ]; then
  echo "warn SF Symbols with no VoiceOver label nearby: $n (budget $ICON_BUDGET), lower the budget in scripts/lint.sh"
  unlabelled_icons | sed 's/^/     /'
else
  echo "ok   SF Symbols with no VoiceOver label nearby: $n (at budget)"
fi
budget "animations must respect Reduce Motion (withAnimation/.animation)" \
       'withAnimation|\.animation\(' 0 \
       "gate on accessibilityReduceMotion"
budget "no Task.detached / DispatchQueue.main.sync in app code" \
       'Task\.detached|DispatchQueue\.main\.sync' 0 \
       "long work runs off @MainActor via an actor or a background queue"

echo ""
if [ "$fail" -eq 0 ]; then echo "lint passed"; else echo "lint failed"; fi
exit $fail
