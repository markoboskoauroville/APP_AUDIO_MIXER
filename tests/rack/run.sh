#!/bin/bash
# The rack as it is drawn (v60): builds the app on this Mac when a source is newer, runs a bench copy of it. The running mixer is not touched.
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tools/test_v60.py "$A" "$@"; R=$?
python3 tests/rack/test_alone.py "$A" "$@" || R=1        # v87 (AAM-IO3): In is out, a click on one plug-in turns on that one alone
exit $R
