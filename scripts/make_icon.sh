#!/bin/bash
# 从 scripts/make_icon.py 生成 1024 图，再打 icns（应用图标）
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 scripts/make_icon.py
ICONSET="packaging/icon/AppIcon.iconset"
rm -rf "$ICONSET" packaging/icon/AppIcon.icns
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s packaging/icon/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s*2))
  sips -z $d $d packaging/icon/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o packaging/icon/AppIcon.icns
rm -rf "$ICONSET"
echo "✅ packaging/icon/AppIcon.icns"
