#!/bin/bash
# The mono rack (v59) and the logic tests, on this Mac: nothing installed, nothing played, the running mixer untouched.
#   run.sh [mono|logic]     no word = both.  Exit 0 = green. The parts run side by side.
cd "$(dirname "$0")/../.." || exit 1
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
C="app/Logic.swift app/Resample.swift app/KeyFeed.swift app/Chain.swift app/Place.swift"; bad=0
mono() {
  swiftc -swift-version 5 -o "$D/mono" $C tests/mono/main.swift || return 1
  local pids=() names=() k=0 r=0
  for t in "NNRM:ksWV own" "NNRM:ksWV aam" "NNRM:ksWV on" "lpas:appl,NNRM:ksWV,lpas:appl own" "NNRS:ksWV own" "NNRS:ksWV aam"; do
    "$D/mono" $t > "$D/$k.txt" 2>&1 & pids+=($!); names+=("$t"); k=$((k+1))
  done
  for k in "${!pids[@]}"; do wait "${pids[$k]}"; e=$?; [ $e = 0 ] || r=1; echo "== ${names[$k]} (exit $e)"; cat "$D/$k.txt"; done
  return $r
}
logic() {
  clang -O1 -w -c -o "$D/probe.o" tests/probe/Register.c && swiftc -swift-version 5 -o "$D/logic" $C tests/logic/Sidechain.swift tests/logic/PlaceTests.swift tests/logic/main.swift "$D/probe.o" -framework AudioToolbox || return 1
  "$D/logic" > "$D/logic.txt" 2>&1; local e=$?; echo "== logic (exit $e)"; grep -v '^ok' "$D/logic.txt"; grep -c '^ok' "$D/logic.txt"; return $e
}
case "$1" in mono) mono; exit $?;; logic) logic; exit $?;; esac
mono > "$D/m" 2>&1 & a=$!; logic > "$D/l" 2>&1 & b=$!
wait $a || bad=1; wait $b || bad=1; cat "$D/m" "$D/l"; exit $bad
