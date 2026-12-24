#!/bin/bash
# Menu-bar glyph gate: the status item must draw MenuBarGlyph, and that image must be the 18 x 18 pt template
# the menu bar relies on. Compiles the production glyph with scripts/menubar_glyph_check/main.swift and runs it.
# usage: scripts/check_menubar_glyph.sh [<directory for glyph_1x.png / glyph_2x.png>]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GLYPH="$ROOT/Sources/LaunchDockApp/MenuBarGlyph.swift"
DELEGATE="$ROOT/Sources/LaunchDockApp/AppDelegate.swift"
CHECKER="$ROOT/scripts/menubar_glyph_check/main.swift"

fail() {
  echo "MENU-BAR GLYPH FAIL: $*" >&2
  exit 1
}

[ -f "$GLYPH" ] || fail "missing $GLYPH"
[ -f "$CHECKER" ] || fail "missing $CHECKER"

# The status item must draw the glyph, not the system symbol it replaced.
grep -q 'MenuBarGlyph.image()' "$DELEGATE" || fail "AppDelegate.swift never assigns MenuBarGlyph.image()"
if grep -q 'systemSymbolName: "square.grid.3x3.fill"' "$DELEGATE"; then
  fail "AppDelegate.swift still assigns the square.grid.3x3.fill system symbol"
fi

TMP="$(mktemp -d /tmp/launchdock-glyph.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
if ! swiftc -O "$GLYPH" "$CHECKER" -o "$TMP/menubar-glyph-check" >"$TMP/build.log" 2>&1; then
  cat "$TMP/build.log" >&2
  fail "glyph checker failed to compile"
fi

OUT="${1:-}"
"$TMP/menubar-glyph-check" ${OUT:+"$OUT"}
