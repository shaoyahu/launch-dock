#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
mkdir -p "$BUILD"

build_app() {
  local name="$1"
  local source="$2"
  local bundle_id="$3"
  local lsuielement="$4"
  local app="$BUILD/$name.app"

  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS"

  swiftc -swift-version 5 -O "$source" \
    -o "$app/Contents/MacOS/$name" \
    -framework AppKit -framework CoreGraphics -framework QuartzCore -framework ApplicationServices

  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>${name}</string>
  <key>CFBundleIdentifier</key><string>${bundle_id}</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>${name}</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><${lsuielement}/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

  codesign --force --sign - "$app" >/dev/null 2>&1
}

build_app "LaunchDockPrototype" "$ROOT/LaunchDockPrototype/main.swift" "com.launchdock.prototype" "true"
build_app "FullscreenTest" "$ROOT/FullscreenTest/main.swift" "com.launchdock.fullscreentest" "false"
build_app "ResizeTest" "$ROOT/ResizeTest/main.swift" "com.launchdock.resizetest" "false"

swiftc -swift-version 5 -O "$ROOT/MouseTool.swift" \
  -o "$BUILD/MouseTool" \
  -framework CoreGraphics -framework Foundation

swiftc -swift-version 5 -O "$ROOT/ActivateTool.swift" \
  -o "$BUILD/ActivateTool" \
  -framework AppKit -framework Foundation

swiftc -swift-version 5 -O "$ROOT/ScreenTool.swift" \
  -o "$BUILD/ScreenTool" \
  -framework AppKit -framework CoreGraphics -framework Foundation

echo "Built:"
ls -ld "$BUILD/LaunchDockPrototype.app" "$BUILD/FullscreenTest.app" "$BUILD/ResizeTest.app" "$BUILD/MouseTool" "$BUILD/ActivateTool" "$BUILD/ScreenTool"
