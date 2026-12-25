#!/bin/bash
# AAM-IO0: one sum on two output devices, measured on BlackHole 2ch + BlackHole 16ch. Plays nothing on a speaker, sets nothing on a device.
#   run.sh <seconds> <level, 0 = silence> <skew ppm>
# The binary is called arkaudiod because the installed mixer never taps a process of that name (app/Engine.swift, routers): any other
# name would become a strip of the mixer he listens through, muted here and played on his speakers.
cd "$(dirname "$0")/../.." || exit 1
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
swiftc -O -swift-version 5 -o "$D/arkaudiod" app/Logic.swift app/Resample.swift app/Convert.swift tests/io/main.swift || exit 1
"$D/arkaudiod" "${1:-10}" "${2:-0}" "${3:-0}"
