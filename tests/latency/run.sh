#!/bin/bash
# v71 (AAM-L1): Low / Mid / High and the dropout counter. Bench copy, and real CoreAudio on BlackHole 2ch only; the running mixer and his speakers are not touched.
#   run.sh [picture folder] [--short]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/latency/test_latency.py "$A" "$@"
