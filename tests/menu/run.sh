#!/bin/bash
# AAM-M1 (v65): the right-click menu of a strip: mute, reset the fader, bypass the rack, colour, output; and its API. Bench copy, no tap, no device touched.
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/menu/test_menu.py "$A" "$@"
