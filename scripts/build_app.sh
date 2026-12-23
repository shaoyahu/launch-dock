#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Prefer a universal binary (arm64 + x86_64); fall back to the host architecture.
UNIVERSAL_ARCHS="arm64 x86_64"
BIN_DIR="$(swift build -c release --show-bin-path)"
if swift build -c release --arch arm64 --arch x86_64 --product LaunchDock >/dev/null 2>&1; then
  CANDIDATE_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path | tail -1)"
  if [ -f "$CANDIDATE_DIR/LaunchDock" ] && lipo -archs "$CANDIDATE_DIR/LaunchDock" | grep -qw x86_64 && lipo -archs "$CANDIDATE_DIR/LaunchDock" | grep -qw arm64; then
    BIN_DIR="$CANDIDATE_DIR"
  else
    swift build -c release --product LaunchDock
  fi
else
  swift build -c release --product LaunchDock
fi

APP="$ROOT/dist/LaunchDock.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/LaunchDock" "$APP/Contents/MacOS/LaunchDock"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
    <string>zh-Hans</string>
  </array>
  <key>CFBundleDisplayName</key><string>LaunchDock</string>
  <key>CFBundleExecutable</key><string>LaunchDock</string>
  <key>CFBundleIdentifier</key><string>com.launchdock.app</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>LaunchDock</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

SIGN_ID="${LAUNCHDOCK_SIGN_IDENTITY:--}"
if [ "$SIGN_ID" = "-" ]; then
  codesign --force --sign - "$APP" >/dev/null
else
  # A stable signing identity (even self-signed) keeps Accessibility grants across updates.
  codesign --force --sign "$SIGN_ID" --options runtime "$APP" >/dev/null
fi

echo "Built $APP"
echo "  arch: $(lipo -archs "$APP/Contents/MacOS/LaunchDock")"
echo "  signing identity: $SIGN_ID"
