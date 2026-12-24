#!/bin/bash
# The GitHub runner only: builds the test unit and puts it where macOS looks for Audio Units.
set -e
cd "$(dirname "$0")"
D="$HOME/Library/Audio/Plug-Ins/Components/AAMProbe.component"; rm -rf "$D"; mkdir -p "$D/Contents/MacOS"
clang -O1 -w -bundle -o "$D/Contents/MacOS/AAMProbe" Probe.c -framework AudioToolbox -framework CoreFoundation
unit() { echo "<dict><key>type</key><string>aufx</string><key>subtype</key><string>$1</string><key>manufacturer</key><string>MaTe</string><key>name</key><string>Mantra Test: $2</string><key>description</key><string>$2</string><key>factoryFunction</key><string>ProbeFactory</string><key>version</key><integer>1</integer><key>sandboxSafe</key><true/></dict>"; }
cat > "$D/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>test.aam.probe</string><key>CFBundleExecutable</key><string>AAMProbe</string>
<key>CFBundleName</key><string>AAMProbe</string><key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleShortVersionString</key><string>1</string><key>CFBundleVersion</key><string>1</string>
<key>AudioComponents</key><array>$(unit SdSt ProbeStereo)$(unit SdMo ProbeMono)</array>
</dict></plist>
PL
codesign --force -s - "$D"
killall -9 AudioComponentRegistrar 2>/dev/null || true
for i in 1 2 3 4 5 6 7 8 9 10; do auval -a 2>/dev/null | grep -q 'SdSt MaTe' && { echo "test unit installed"; exit 0; }; sleep 1; done
echo "the test unit is not listed"; auval -a | tail -5; exit 1
