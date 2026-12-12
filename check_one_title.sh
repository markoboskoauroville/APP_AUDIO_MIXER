#!/bin/bash
# GUARD "one title only" (Marko 15.11.2026, MANTRA_MANIFEST modules/one-title-only.md), adapted from MANTRA_ROOM/mac.
# Fails when a window is created without the system title hidden while the app draws its own title (the header "AAM").
cd "$(dirname "$0")/app" || exit 1
fail=0
for f in $(grep -l "NSWindow(\|NSPanel(" *.swift); do
  grep -q "titleVisibility = .hidden" "$f" || { echo "FAIL $f creates a window but never sets titleVisibility = .hidden"; fail=1; }
done
grep -q "func enforceOneTitle" *.swift || { echo "FAIL enforceOneTitle() is missing"; fail=1; }
for h in windowDidBecomeKey windowDidResize windowDidEnterFullScreen windowDidExitFullScreen; do
  grep -q "func $h.*enforceOneTitle" *.swift || { echo "FAIL $h does not call enforceOneTitle"; fail=1; }
done
grep -A4 "func setOnTop" *.swift | grep -q enforceOneTitle || { echo "FAIL the TOP toggle does not re-enforce the title"; fail=1; }
grep -q "titleVisibility = .visible" *.swift && { echo "FAIL titleVisibility = .visible found"; fail=1; }
[ $fail = 0 ] && echo "one title only: OK"
exit $fail
