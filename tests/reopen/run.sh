#!/bin/bash
# AAM-W2 (v69): a plug-in shows its interface at EVERY opening, in its floating window and in the side rack. Bench copy; the running mixer is not touched.
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/reopen/test_reopen.py "$A" "$@"
