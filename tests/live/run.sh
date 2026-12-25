#!/bin/bash
# The INSTALLED mixer, live: quiet speech (peak -22 dB, 9 s, heard on the speakers) from a player with a bundle id. Changes nothing in the mixer.
# Speech, not a tone: Clarity Vx takes a tone away, and the master rack then looks dead.
cd "$(dirname "$0")" || exit 1
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT; A="$D/AAM Tone.app/Contents"; mkdir -p "$A/MacOS"
swiftc -O -o "$A/MacOS/tone" Player.swift 2>/dev/null || { echo "the player did not build"; exit 1; }
echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>community.auroville.aamtone</string><key>CFBundleName</key><string>AAM Tone</string><key>CFBundleExecutable</key><string>tone</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' > "$A/Info.plist"
codesign --force -s - "$D/AAM Tone.app" 2>/dev/null
say -o "$D/v.aiff" "This is a short test of the voice through the mixer. One, two, three, four, five, six, seven, eight, nine, ten. The quick brown fox jumps over the lazy dog."
sox "$D/v.aiff" -r 48000 -c 2 -b 16 "$D/v.wav" gain -n -22
open -g -n "$D/AAM Tone.app" --args 9 -34 "$D/v.wav" --aam-test
python3 live.py
