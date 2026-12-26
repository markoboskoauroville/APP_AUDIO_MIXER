#!/bin/bash
# v73 (AAM-R1): the input device's rate, chosen left of its name. Bench copy and real CoreAudio on BlackHole 2ch and 16ch only; no other device is set, both get their rates back.
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/inrate/test_inrate.py "$A" "$@"
