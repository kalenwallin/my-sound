#!/bin/sh
# Plays a quiet tone for a few seconds. MySound needs its audio permission first.
set -e
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
app="$work/MySound.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.4" \
  $(ls Sources/*.swift | grep -v MySound.swift) test/playback.swift -o "$app/Contents/MacOS/MySound"
if [ -z "$SIGN_IDENTITY" ] && [ -f signing.local ]; then . ./signing.local; fi
identity=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
codesign --force --options runtime --sign "$identity" "$app"
python3 - "$work/tone.wav" <<'PY'
import math, struct, sys, wave
with wave.open(sys.argv[1], "wb") as file:
    file.setparams((2, 2, 48000, 0, "NONE", ""))
    for i in range(48000 * 30):
        value = int(3000 * math.sin(i * 2 * math.pi * 330 / 48000))
        file.writeframesraw(struct.pack("<hh", value, value))
PY
# Opened, not run, so macOS checks MySound's permission instead of the terminal's.
open -n -g "$app" --args "$work"
for _ in $(seq 60); do [ -f "$work/result.txt" ] && break; sleep 0.5; done
cat "$work/result.txt"
! grep -q FAIL "$work/result.txt"
