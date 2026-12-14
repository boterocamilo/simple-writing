#!/bin/zsh
# Keystroke benchmark, base against branch: runs the same benchmark on BASE (a git ref, default
# origin/main) in a temporary worktree and on the working tree, five rounds each, interleaved so
# both see the same machine load, and fails when the branch's median is clearly slower.
#
#   scripts/bench-compare.sh [base-ref]        BENCH_ROUNDS=5  BENCH_TOLERANCE=1.25
#
# Both sides use this checkout's Vendor/HarperBridge.xcframework (build it first). A shared CI
# runner is noisy, so the gate is loose: branch median > base median x tolerance + 2 ms.
setopt pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
BASE=${1:-origin/main}
ROUNDS=${BENCH_ROUNDS:-5}
TOLERANCE=${BENCH_TOLERANCE:-1.25}
WORK=$(mktemp -d)/base
trap 'git -C "$ROOT" worktree remove --force "$WORK" >/dev/null 2>&1' EXIT

git worktree add --detach "$WORK" "$BASE" >/dev/null || { echo "cannot check out $BASE"; exit 2; }
mkdir -p "$WORK/Vendor/HarperBridge"
ln -sfn "$ROOT/Vendor/HarperBridge/HarperBridge.xcframework" "$WORK/Vendor/HarperBridge/HarperBridge.xcframework"

p50() { grep -oE 'analyze_p50_ms=[0-9.]+' | tail -1 | cut -d= -f2; }
run() { (cd "$1" && SIMPLE_BENCH=1 swift test --filter keystrokeLatency 2>&1) | p50; }

# Build both once so compile time never lands in a timed round.
(cd "$WORK" && swift build --build-tests >/dev/null 2>&1) || { echo "base does not build"; exit 2; }
swift build --build-tests >/dev/null 2>&1 || { echo "branch does not build"; exit 2; }

typeset -a base branch
for i in $(seq 1 $ROUNDS); do
  b=$(run "$WORK"); r=$(run "$ROOT")
  [[ -n $r ]] || { echo "the branch's benchmark produced no result"; exit 2; }
  [[ -n $b ]] || { echo "base has no keystroke benchmark (branch: $r ms); nothing to compare"; exit 0; }
  base+=($b); branch+=($r)
  echo "round $i: base ${base[-1]} ms, branch ${branch[-1]} ms"
done

median() { printf '%s\n' "$@" | sort -n | awk '{a[NR]=$1} END {print (NR%2 ? a[(NR+1)/2] : (a[NR/2]+a[NR/2+1])/2)}'; }
B=$(median $base); R=$(median $branch)
echo "keystroke p50 median: base $B ms, branch $R ms (gate: branch <= base x $TOLERANCE + 2)"
awk -v b="$B" -v r="$R" -v t="$TOLERANCE" 'BEGIN { exit !(r <= b * t + 2) }' || { echo "branch is slower than base"; exit 1; }
