#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "== [1/6] swift build =="
swift build

echo "== [2/6] core tests (custom executable runner; XCTest/Swift Testing macros unavailable in CLT) =="
swift run LaunchDockTests

echo "== [3/6] build app bundle =="
bash scripts/build_app.sh

echo "== [4/6] public-API / permission / signature audit =="
bash scripts/audit.sh "$ROOT/Sources" "$ROOT/dist/LaunchDock.app"

echo "== [5/6] localization hygiene gate =="
python3 scripts/check_localization.py "$ROOT"

echo "== [6/6] docs & hygiene =="
for f in LICENSE README.md docs/PLAN.md scripts/ui_harness/run.sh scripts/window_avoidance_harness/run.sh scripts/window_avoidance_harness/run.py scripts/check_localization.py assets/icon/AppIcon.svg assets/icon/AppIcon.icns scripts/make_icon.sh; do
  [ -f "$f" ] || { echo "missing required file: $f" >&2; exit 1; }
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
