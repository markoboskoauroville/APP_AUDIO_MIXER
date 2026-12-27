#!/bin/bash
# AAM-D2 (v86): a plug-in switched off sleeps: no processing power, no click, the same latency and settings. Bench copy; the running mixer is not touched.
#   run.sh      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/sleep/test_sleep.py "$A" "$@"
