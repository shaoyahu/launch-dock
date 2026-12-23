#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCES="${1:-$ROOT/Sources}"
APP="${2:-$ROOT/dist/LaunchDock.app}"
BIN="$APP/Contents/MacOS/LaunchDock"
PLIST="$APP/Contents/Info.plist"

fail() {
  echo "AUDIT FAIL: $*" >&2
  exit 1
}

[ -d "$SOURCES" ] || fail "sources directory missing: $SOURCES"
[ -x "$BIN" ] || fail "app binary missing: $BIN (run scripts/build_app.sh first)"
[ -f "$PLIST" ] || fail "Info.plist missing: $PLIST"

# 1) Source audit: private frameworks / capture APIs / undocumented AX constant.
FORBIDDEN_SOURCE='MultitouchSupport|SkyLight|CGSSpace|CGSCopyManagedDisplaySpaces|CGSGetActiveSpace|_CGSDefaultConnection|CGWindowListCreateImage|ScreenCaptureKit|SCShareableContent|SCScreenshotManager|SCStream|CGEventTapCreate|kAXStatusLabelAttribute'
TMP="$(mktemp /tmp/launchdock-audit.XXXXXX)"
if grep -RInE --include='*.swift' "$FORBIDDEN_SOURCE" "$SOURCES" >"$TMP" 2>/dev/null; then
  cat "$TMP" >&2
  rm -f "$TMP"
  fail "forbidden private/capture API reference in source"
fi
rm -f "$TMP"

# 2) Linked framework audit.
if otool -L "$BIN" | grep -Ei 'MultitouchSupport|SkyLight|ScreenCaptureKit|ReplayKit|OpenGL\.framework.*private|CGS\.framework' >&2; then
  fail "forbidden framework linked"
fi

# 3) Undefined symbol audit (private APIs).
if nm -u "$BIN" 2>/dev/null | grep -E '(^|[[:space:]])(_{1,2})?(CGS[A-Za-z]|SLS[A-Za-z]|SkyLight|MultitouchSupport|CGWindowListCreateImage|SCScreenshotManager|SCShareableContent)' >&2; then
  fail "forbidden private symbol referenced"
fi

# 4) Info.plist audit: accessory app, no privacy usage keys.
if ! /usr/libexec/PlistBuddy -c "Print :LSUIElement" "$PLIST" 2>/dev/null | grep -q true; then
  fail "LSUIElement must be true (accessory app, no Dock icon)"
fi
for key in \
  NSMicrophoneUsageDescription \
  NSCameraUsageDescription \
  NSScreenCaptureUsageDescription \
  NSAppleEventsUsageDescription \
  NSLocationUsageDescription \
  NSContactsUsageDescription \
  NSDesktopFolderUsageDescription \
  NSDocumentsFolderUsageDescription \
  NSDownloadsFolderUsageDescription; do
  if /usr/libexec/PlistBuddy -c "Print :$key" "$PLIST" >/dev/null 2>&1; then
    fail "unexpected privacy usage key in Info.plist: $key"
  fi
done

# 4b) Localization metadata: English is the development/default language and both ship.
REGION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDevelopmentRegion' "$PLIST" 2>/dev/null || true)"
[ "$REGION" = "en" ] || fail "CFBundleDevelopmentRegion must be en (got: $REGION)"
LOC0="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleLocalizations:0' "$PLIST" 2>/dev/null || true)"
LOC1="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleLocalizations:1' "$PLIST" 2>/dev/null || true)"
[ "$LOC0" = "en" ] || fail "CFBundleLocalizations[0] must be en (got: $LOC0)"
[ "$LOC1" = "zh-Hans" ] || fail "CFBundleLocalizations[1] must be zh-Hans (got: $LOC1)"

# 5) Signature validity (ad-hoc or a stable identity).
codesign --verify --deep --strict "$APP" >/dev/null 2>&1 || fail "codesign --verify failed"

echo "audit passed: $SOURCES -> $APP"
