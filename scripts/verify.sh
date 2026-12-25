#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "== [1/7] swift build =="
swift build

echo "== [2/7] core tests (custom executable runner; XCTest/Swift Testing macros unavailable in CLT) =="
swift run LaunchDockTests

echo "== [3/7] build app bundle =="
bash scripts/build_app.sh

echo "== [4/7] public-API / permission / signature audit =="
bash scripts/audit.sh "$ROOT/Sources" "$ROOT/dist/LaunchDock.app"

echo "== [5/7] localization hygiene gate =="
python3 scripts/check_localization.py "$ROOT"

echo "== [6/7] menu-bar glyph gate =="
bash scripts/check_menubar_glyph.sh

echo "== [7/7] docs & hygiene =="
for f in LICENSE README.md docs/PLAN.md scripts/setup_signing.sh scripts/ui_harness/run.sh scripts/window_avoidance_harness/run.sh scripts/window_avoidance_harness/run.py scripts/check_localization.py scripts/check_menubar_glyph.sh scripts/menubar_glyph_check/main.swift assets/icon/AppIcon.svg assets/icon/AppIcon.icns scripts/make_icon.sh; do
  [ -f "$f" ] || { echo "missing required file: $f" >&2; exit 1; }
done
for script in scripts/*.sh; do
  bash -n "$script"
done
# @State requires the SwiftUIMacros plugin, which Command Line Tools lacks; the app uses
# @StateObject for local view state instead.
if grep -RInE --include='*.swift' '@State[[:space:]]' Sources/LaunchDockApp; then
  echo "disallowed @State macro used; use @StateObject instead" >&2
  exit 1
fi
# Every launchd path that asks for accessibility must go through the Core permission wrapper.
if grep -RInE --include='*.swift' 'AXIsProcessTrusted\(' Sources/LaunchDockApp; then
  echo "direct AXIsProcessTrusted call in app target; use LaunchDockCore.AccessibilityPermission" >&2
  exit 1
fi

echo "verify passed"
