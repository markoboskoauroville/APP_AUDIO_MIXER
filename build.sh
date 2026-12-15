#!/bin/sh
# build.sh: Application Audio Mixer (Mantra).app, swiftc straight, signed "${SIGN:-Mantra Apps}". Run by the GitHub workflow only.
set -e
cd "$(dirname "$0")"
V=$(sed -n 's/^let VERSION = \([0-9]*\)/\1/p' app/App.swift)
NAME="Application Audio Mixer (Mantra)"
APP="build/$NAME.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -parse-as-library -o "$APP/Contents/MacOS/AppAudioMixer" app/*.swift
I=build/AppIcon.iconset; rm -rf $I; mkdir -p $I
if [ -d icon/AppIcon.iconset ]; then
  cp icon/AppIcon.iconset/*.png $I/          # v26: the outline icon, every size drawn by icon/make_icon.py
else
for s in 16 32 128 256 512; do
  sips -z $s $s icon/six_1024.png --out $I/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) icon/six_1024.png --out $I/icon_${s}x${s}@2x.png >/dev/null
done
fi
iconutil -c icns $I -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleDisplayName</key><string>$NAME</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>community.auroville.appaudiomixer</string>
<key>CFBundleExecutable</key><string>AppAudioMixer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$V</string>
<key>CFBundleVersion</key><string>$V</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Application Audio Mixer shows the level of the Mac's sound input on a thin meter under its name. Nothing is recorded or stored.</string>
<key>NSAudioCaptureUsageDescription</key><string>Application Audio Mixer sets the level of each app that makes sound and shows it on a meter.</string>
</dict></plist>
PL
codesign --force -s "${SIGN:-Mantra Apps}" "$APP"
echo "built $APP (v$V)"
