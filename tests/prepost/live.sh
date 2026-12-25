#!/bin/bash
# AAM-P1 on the INSTALLED mixer, real CoreAudio: a quiet tone (-34 dB, 12 s, heard) from a test player; only that player's own strip gets a low pass,
# the fader at -12 dB and PRE/POST. Its strip goes with it, and the settings it left are deleted.
cd "$(dirname "$0")/../live" || exit 1
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT; A="$D/AAM Place.app/Contents"; mkdir -p "$A/MacOS"; ID=community.auroville.aamplace
swiftc -O -o "$A/MacOS/tone" Player.swift 2>/dev/null || { echo "the player did not build"; exit 1; }
echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>$ID</string><key>CFBundleName</key><string>AAM Place</string><key>CFBundleExecutable</key><string>tone</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>" > "$A/Info.plist"
codesign --force -s - "$D/AAM Place.app" 2>/dev/null
sox -n -r 48000 -c 2 -b 16 "$D/v.wav" synth 12 sine 440 gain -34
open -g -n "$D/AAM Place.app" --args 12 -34 "$D/v.wav" --aam-test
python3 ../prepost/live.py; e=$?
for k in db rack; do defaults delete community.auroville.appaudiomixer "$k.$ID" 2>/dev/null; done; exit $e
