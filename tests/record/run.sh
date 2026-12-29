#!/bin/bash
# AAM-RC1 (v110): RECORD on every channel: a WAV per channel, taken before the mute. Bench copy, then a real tap on BlackHole 2ch (nothing on a speaker, the running mixer is not touched).
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/record/test_record.py "$A" "$@"
