#!/bin/bash
# AB1 (v67): the In button of every rack: the whole chain in and out, the same state as the menu and POST /rack. Bench copy (no tap); the running mixer is not touched.
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/inout/test_inout.py "$A" "$@"
