#!/bin/bash
# AAM-L1 on the INSTALLED mixer and the device he listens through: a tone at -60 dB (45 s) from a test player, 24 quick switches, 8 s of each setting.
# Only when nobody is at the Mac; his setting is put back.
cd "$(dirname "$0")/../live" || exit 1
[ "$(ioreg -c IOHIDSystem -d 4 | grep -m1 HIDIdleTime | grep -o '[0-9]*$')" -gt 120000000000 ] || { echo "somebody is at the Mac: not run"; exit 2; }
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT; A="$D/AAM Lat.app/Contents"; mkdir -p "$A/MacOS"; ID=community.auroville.aamlat
swiftc -O -o "$A/MacOS/tone" Player.swift 2>/dev/null || { echo "the player did not build"; exit 1; }
echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>$ID</string><key>CFBundleName</key><string>AAM Lat</string><key>CFBundleExecutable</key><string>tone</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>" > "$A/Info.plist"
codesign --force -s - "$D/AAM Lat.app" 2>/dev/null; sox -n -r 48000 -c 2 -b 24 "$D/v.wav" synth 45 sine 440 gain -60
open -g -n "$D/AAM Lat.app" --args 45 -60 "$D/v.wav" --aam-test
python3 ../latency/installed.py; exit $?
