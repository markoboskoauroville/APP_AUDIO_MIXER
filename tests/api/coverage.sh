#!/bin/bash
# AAM-A1: every function of the mixer has an API route. Walks docs/API_COVERAGE.md on the bench: each route is called, the state read back through GET;
# a control of app/ that no row names, or a row without a route, is red. The installed mixer is not touched.      exit 0 = green, 2 = not run
#   coverage.sh --rows update,skin   the gate of one step: these rows and every row that has a route (never one that can take the front window)
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/api/coverage.py "$A" "$@"
