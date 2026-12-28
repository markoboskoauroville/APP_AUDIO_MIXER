#!/bin/bash
# v92 (AAM-N3): RateChain.at, offline: no device, no window, no sound.      exit 0 = green
cd "$(dirname "$0")/../../.." || exit 1
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
swiftc -O -o "$D/chain" tests/latency/chain/main.swift app/Resample.swift app/Logic.swift 2>"$D/log" || { grep error: "$D/log"; exit 1; }
"$D/chain"
