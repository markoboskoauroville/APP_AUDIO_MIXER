#!/bin/bash
# AAM-MM1 (v95): the MIDI button and its map mode: a fader learns a controller. Bench copy, the test's own virtual MIDI source; the running mixer is not touched, no sound.
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
r=0; for t in tests/midi/test_*.py; do python3 "$t" "$A" "$@" || r=1; done; exit $r
