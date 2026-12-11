#!/bin/sh
# 시안 SVG를 1024×1024 PNG로, 비교표를 compare.png로 뽑는다.
# CHROME 환경 변수로 Chrome/Chromium(headless) 경로를 바꿀 수 있다.
set -e
cd "$(dirname "$0")"
CHROME="${CHROME:-$HOME/Library/Caches/ms-playwright/chromium_headless_shell-1255/chrome-headless-shell-mac-arm64/chrome-headless-shell}"
OUT=..
for f in *.svg; do
  name="${f%.svg}"
  "$CHROME" --headless --hide-scrollbars --force-device-scale-factor=1 \
    --window-size=1024,1024 --default-background-color=00000000 \
    --screenshot="$OUT/$name.png" "file://$PWD/$f" >/dev/null 2>&1
done
"$CHROME" --headless --hide-scrollbars --force-device-scale-factor=1 \
  --window-size=1600,824 --screenshot="$OUT/compare.png" "file://$PWD/compare.html" >/dev/null 2>&1
ls -1 "$OUT"/*.png
