#!/bin/bash
# AAM-RO1 (v83): the right-click menu of the menu-bar icon lists the output devices first, then the input devices. Bench copy; no device is changed.
#   run.sh [picture folder]      exit 0 = green
cd "$(dirname "$0")/../.." || exit 1
A="build/Application Audio Mixer (Mantra).app"; B="$A/Contents/MacOS/AppAudioMixer"
if [ ! -x "$B" ] || [ -n "$(find app icon build.sh -newer "$B" -type f | head -1)" ]; then ./build.sh >/dev/null 2>build/build.log || { grep error: build/build.log; echo "the build failed"; exit 1; }; fi
python3 tests/iconmenu/test_iconmenu.py "$A" "$@"
