#!/bin/sh
# Renders AppIcon.icns from logo.svg. Needs Chromium: CHROME=/path/to/chrome art/render-icon.sh
set -e
cd "$(dirname "$0")"
chrome=${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
work=$(mktemp -d)
cat > "$work/icon.html" <<HTML
<style>body{margin:0}div{position:absolute;left:100px;top:100px;width:824px;height:824px;border-radius:186px;
background:linear-gradient(#3a1c3c,#1d0f1f);box-shadow:0 10px 20px #0005}svg{position:absolute;left:132px;top:132px;width:560px}</style>
<div>$(cat logo.svg)</div>
HTML
"$chrome" --headless --disable-gpu --default-background-color=00000000 --window-size=1024,1024 \
  --screenshot="$work/1024.png" "file://$work/icon.html" 2>/dev/null
mkdir "$work/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size "$work/1024.png" --out "$work/AppIcon.iconset/icon_${size}x$size.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$work/1024.png" --out "$work/AppIcon.iconset/icon_${size}x$size@2x.png" >/dev/null
done
iconutil -c icns "$work/AppIcon.iconset" -o AppIcon.icns
rm -r "$work"
