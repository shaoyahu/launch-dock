#!/bin/bash
# Regenerates assets/icon/AppIcon.icns from assets/icon/AppIcon.svg.
#
# The .icns is committed, so building the app never needs this script; run it only after editing the SVG.
# Needs librsvg (brew install librsvg) for rsvg-convert and Xcode Command Line Tools for iconutil.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/assets/icon/AppIcon.svg"
OUT="$ROOT/assets/icon/AppIcon.icns"

[ -f "$SRC" ] || { echo "missing icon source: $SRC" >&2; exit 1; }

RSVG="${RSVG_CONVERT:-$(command -v rsvg-convert || true)}"
[ -n "$RSVG" ] || { echo "rsvg-convert not found (brew install librsvg)" >&2; exit 1; }

WORK="$(mktemp -d /tmp/launchdock-icon.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"

# Render every representation straight from the vector source instead of downscaling one master.
render() { "$RSVG" -w "$2" -h "$2" "$SRC" -o "$ICONSET/icon_$1.png"; }
render 16x16 16
render 16x16@2x 32
render 32x32 32
render 32x32@2x 64
render 128x128 128
render 128x128@2x 256
render 256x256 256
render 256x256@2x 512
render 512x512 512
render 512x512@2x 1024

iconutil -c icns "$ICONSET" -o "$OUT"
echo "Wrote $OUT"
