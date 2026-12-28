#!/bin/bash
# AAM-G1 (v90): no green drawn anywhere in the mixer. Bench copy; the running mixer is not touched, nothing sounds.
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/green/test_green.py "$A" "$@"
