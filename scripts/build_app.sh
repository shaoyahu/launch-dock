#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${LAUNCHDOCK_VERSION:-0.7.2}"
BUILD="${LAUNCHDOCK_BUILD:-10}"
case "$BUILD" in
  ''|*[!0-9]*) echo "LAUNCHDOCK_BUILD must be a positive integer (got: $BUILD)" >&2; exit 1 ;;
esac
[ "$BUILD" -gt 0 ] || { echo "LAUNCHDOCK_BUILD must be a positive integer (got: $BUILD)" >&2; exit 1; }
case "$VERSION" in
  ''|*[!0-9.]*) echo "LAUNCHDOCK_VERSION must be a dotted numeric version (got: $VERSION)" >&2; exit 1 ;;
esac

# Public half of the Sparkle EdDSA update signing key. The private key is kept outside the
# repository (see scripts/release.sh); losing or replacing it strands installed clients.
PUBLIC_ED_KEY="unLOO7iqqRcQTmTme9IcPIxPLf5nxt2JoQ7lPmcyFyM="
FEED_URL="https://github.com/shaoyahu/launch-dock/releases/latest/download/appcast.xml"

# Fail before the release build when the icon is missing, and before the existing bundle is replaced.
APP="$ROOT/dist/LaunchDock.app"
ICON="$ROOT/assets/icon/AppIcon.icns"
[ -f "$ICON" ] || { echo "missing app icon: $ICON (run scripts/make_icon.sh)" >&2; exit 1; }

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

SPARKLE_FW="$(find "$ROOT/.build/artifacts" -type d -path '*/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework' 2>/dev/null | head -1)"
[ -n "$SPARKLE_FW" ] && [ -x "$SPARKLE_FW/Versions/B/Sparkle" ] || {
  echo "missing Sparkle.framework under .build/artifacts (swift build did not resolve Sparkle?)" >&2
  exit 1
}

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/LaunchDock" "$APP/Contents/MacOS/LaunchDock"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
ditto "$SPARKLE_FW" "$APP/Contents/Frameworks/Sparkle.framework"

cat > "$APP/Contents/Info.plist" <<PLIST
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
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>com.launchdock.app</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>LaunchDock</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.launchdock.drag-item</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.data</string>
      </array>
    </dict>
  </array>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>SUFeedURL</key><string>${FEED_URL}</string>
  <key>SUPublicEDKey</key><string>${PUBLIC_ED_KEY}</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SURequireSignedFeed</key><true/>
  <key>SURequireFeedBundleIdentifier</key><true/>
</dict>
</plist>
PLIST

# Fixed self-signed identity by default, so TCC keys the Accessibility grant to a stable
# designated requirement instead of a per-build cdhash. `LAUNCHDOCK_SIGN_IDENTITY=-`
# remains available for throwaway ad-hoc builds (audit.sh rejects them).
DEFAULT_SIGN_ID="LaunchDock Signing"
SIGN_ID="${LAUNCHDOCK_SIGN_IDENTITY:-$DEFAULT_SIGN_ID}"
SIGNING_DIR="${LAUNCHDOCK_SIGNING_DIR:-$HOME/.config/launchdock/signing}"
DEFAULT_SIGN_KEYCHAIN="$SIGNING_DIR/LaunchDockSigning.keychain-db"
SIGN_KEYCHAIN="${LAUNCHDOCK_SIGN_KEYCHAIN:-}"
# Hardened Runtime stays off: it enables Library Validation, and an ad-hoc/no-Team-ID build
# cannot load Sparkle.framework (shipped ad-hoc signed by the Sparkle project). Only enable it
# after re-signing Sparkle.framework and its helpers with a single Developer ID identity.
if [ "$SIGN_ID" = "-" ]; then
  codesign --force --sign - "$APP" >/dev/null
  echo "WARNING: ad-hoc signed; macOS may treat each rebuild as a new app and reset Accessibility." >&2
else
  if [ -z "$SIGN_KEYCHAIN" ] && [ "$SIGN_ID" = "$DEFAULT_SIGN_ID" ] && [ -f "$DEFAULT_SIGN_KEYCHAIN" ]; then
    SIGN_KEYCHAIN="$DEFAULT_SIGN_KEYCHAIN"
  fi
  if [ -n "$SIGN_KEYCHAIN" ]; then
    [ -f "$SIGN_KEYCHAIN" ] || { echo "missing signing keychain: $SIGN_KEYCHAIN" >&2; exit 1; }
    KEYCHAIN_PASS_FILE="${LAUNCHDOCK_SIGN_KEYCHAIN_PASSWORD_FILE:-${SIGN_KEYCHAIN%.keychain-db}.pass}"
    [ -r "$KEYCHAIN_PASS_FILE" ] || { echo "missing signing keychain password file: $KEYCHAIN_PASS_FILE" >&2; exit 1; }
    security unlock-keychain -p "$(cat "$KEYCHAIN_PASS_FILE")" "$SIGN_KEYCHAIN" >/dev/null
    codesign --force --keychain "$SIGN_KEYCHAIN" --sign "$SIGN_ID" "$APP" >/dev/null
  else
    if ! security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$SIGN_ID\""; then
      echo "signing identity \"$SIGN_ID\" not found. Run 'bash scripts/setup_signing.sh' once, set LAUNCHDOCK_SIGN_IDENTITY to an installed identity, or use '-' for a throwaway ad-hoc build." >&2
      exit 1
    fi
    codesign --force --sign "$SIGN_ID" "$APP" >/dev/null
  fi
  DR="$(codesign -d -r- "$APP" 2>&1 || true)"
  if printf '%s\n' "$DR" | grep -q 'cdhash' \
     || ! printf '%s\n' "$DR" | grep -q 'identifier "com.launchdock.app"' \
     || ! printf '%s\n' "$DR" | grep -Eq 'certificate leaf|anchor apple'; then
    echo "signed app does not have a stable certificate-based designated requirement:" >&2
    printf '%s\n' "$DR" >&2
    exit 1
  fi
fi
codesign --verify --deep --strict "$APP" >/dev/null

echo "Built $APP"
echo "  arch: $(lipo -archs "$APP/Contents/MacOS/LaunchDock")"
echo "  version: $VERSION ($BUILD)"
echo "  signing identity: $SIGN_ID"
if [ "$SIGN_ID" != "-" ]; then
  echo "  designated requirement: $(printf '%s\n' "$DR" | grep -E 'designated =>' | head -1 | sed 's/^[#[:space:]]*//')"
fi
