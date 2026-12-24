#!/bin/sh
# Builds MySound.app and installs it in /Applications. Pass --no-install to only build.
set -e
cd "$(dirname "$0")"
app=dist/MySound.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp art/AppIcon.icns "$app/Contents/Resources/"
swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.4" Sources/*.swift -o "$app/Contents/MacOS/MySound"
# A stable identity keeps the audio permission across rebuilds. "-" signs ad hoc.
# With several certificates, put SIGN_IDENTITY=<hash> in the git-ignored signing.local.
if [ -z "$SIGN_IDENTITY" ] && [ -f signing.local ]; then . ./signing.local; fi
identity=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
codesign --force --options runtime --sign "${identity:--}" "$app"
if [ "$1" = "--no-install" ]; then exit; fi
pkill -x MySound || true
# Opening the new copy fails while the old one is still quitting.
while pgrep -xq MySound; do sleep 0.2; done
rm -rf /Applications/MySound.app
cp -R "$app" /Applications/
# Otherwise macOS could open this copy instead.
rm -rf "$app"
# macOS can need a moment to notice that the old copy is gone.
for _ in 1 2 3 4 5; do open /Applications/MySound.app 2>/dev/null && exit; sleep 0.5; done
echo "Installed, but couldn't open MySound." >&2
exit 1
