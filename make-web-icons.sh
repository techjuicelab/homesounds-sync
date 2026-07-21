#!/bin/bash
#
# icon-source.png 하나에서 웹 브라우저와 홈 화면용 아이콘을 생성합니다.
# 사용: ./make-web-icons.sh [원본.png]  (기본값: icon-source.png)
#
set -euo pipefail
cd "$(dirname "$0")"

SRC="${1:-icon-source.png}"
WEB_DIR="site"

[ -f "$SRC" ] || { echo "❌ 원본 이미지가 없습니다: $SRC"; exit 1; }
WIDTH="$(sips -g pixelWidth "$SRC" | awk '/pixelWidth/ { print $2 }')"
HEIGHT="$(sips -g pixelHeight "$SRC" | awk '/pixelHeight/ { print $2 }')"
[ "$WIDTH" = "$HEIGHT" ] || { echo "❌ 원본 이미지는 정사각형이어야 합니다: $SRC"; exit 1; }

mkdir -p "$WEB_DIR"
cp "$SRC" "$WEB_DIR/icon.png"
sips -z 16 16   "$SRC" --out "$WEB_DIR/favicon-16x16.png"    >/dev/null
sips -z 32 32   "$SRC" --out "$WEB_DIR/favicon-32x32.png"    >/dev/null
sips -z 48 48   "$SRC" --out "$WEB_DIR/favicon.png"          >/dev/null
sips -z 150 150 "$SRC" --out "$WEB_DIR/mstile-150x150.png"   >/dev/null
sips -z 180 180 "$SRC" --out "$WEB_DIR/apple-touch-icon.png" >/dev/null
sips -z 192 192 "$SRC" --out "$WEB_DIR/icon-192.png"         >/dev/null
sips -z 512 512 "$SRC" --out "$WEB_DIR/icon-512.png"         >/dev/null
sips -z 32 32 -s format ico "$SRC" --out "$WEB_DIR/favicon.ico" >/dev/null

echo "✅ favicon·Apple touch·PWA 아이콘 생성 완료 → $WEB_DIR/"
