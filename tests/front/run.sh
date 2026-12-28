#!/bin/bash
# AAM-FR1 (v94): no API route takes the front from the app he works in, and the window still shows. Bench copy; the running mixer is not touched, nothing sounds.
#   run.sh      exit 0 = green, 2 = not run
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/front/test_front.py "$A" "$@"
