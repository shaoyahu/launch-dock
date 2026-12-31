#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

usage() {
  echo "usage: bash scripts/release.sh <version> <build>" >&2
  echo "  e.g. bash scripts/release.sh 0.7.2 10" >&2
  exit 2
}
[ $# -eq 2 ] || usage

VERSION="$1"
BUILD="$2"
case "$VERSION" in
  ''|*[!0-9.]*) echo "version must be a dotted numeric version (got: $VERSION)" >&2; exit 1 ;;
esac
case "$BUILD" in
  ''|*[!0-9]*) echo "build must be a positive integer (got: $BUILD)" >&2; exit 1 ;;
esac
[ "$BUILD" -gt 0 ] || { echo "build must be a positive integer (got: $BUILD)" >&2; exit 1; }

OUT_DIR="$ROOT/artifacts/releases"
ZIP_NAME="LaunchDock-${VERSION}-macOS-universal.zip"
ZIP="$OUT_DIR/$ZIP_NAME"
NOTES="$OUT_DIR/RELEASE_NOTES-v${VERSION}.md"
KEY_FILE="${LAUNCHDOCK_SPARKLE_KEY_FILE:-$HOME/.config/launchdock/sparkle_ed25519.key}"
REPO_URL="https://github.com/shaoyahu/launch-dock"
DOWNLOAD_PREFIX="${REPO_URL}/releases/download/v${VERSION}/"

mkdir -p "$OUT_DIR"
[ ! -e "$ZIP" ] || { echo "refusing to overwrite existing release archive: $ZIP" >&2; exit 1; }

if git -C "$ROOT" rev-parse -q --verify "refs/tags/v${VERSION}" >/dev/null; then
  echo "tag v${VERSION} already exists" >&2
  exit 1
fi

# Sparkle compares CFBundleVersion and ignores updates whose build is not strictly higher.
# Compare against the previous release tag's build (and the local appcast, when present).
PREV_BUILD=""
PREV_TAG="$(git -C "$ROOT" tag --list 'v*' --sort=-version:refname | head -1)"
if [ -n "$PREV_TAG" ]; then
  PREV_SRC="$(git -C "$ROOT" show "${PREV_TAG}:scripts/build_app.sh" 2>/dev/null || true)"
  PREV_BUILD="$(printf '%s\n' "$PREV_SRC" | sed -nE 's/.*LAUNCHDOCK_BUILD:-([0-9]+).*/\1/p' | head -1)"
  if [ -z "$PREV_BUILD" ]; then
    PREV_BUILD="$(printf '%s\n' "$PREV_SRC" | sed -nE 's#.*<key>CFBundleVersion</key><string>([0-9]+)</string>.*#\1#p' | head -1)"
  fi
fi
if [ -z "$PREV_BUILD" ]; then
  PREV_BUILD="$(sed -nE 's/.*LAUNCHDOCK_BUILD:-([0-9]+).*/\1/p' "$ROOT/scripts/build_app.sh" | head -1)"
fi
if [ -n "$PREV_BUILD" ] && [ "$BUILD" -le "$PREV_BUILD" ]; then
  echo "build $BUILD must be greater than the previous release build $PREV_BUILD" >&2
  exit 1
fi
if [ -f "$OUT_DIR/appcast.xml" ]; then
  PREV_APPCAST_BUILD="$(sed -nE 's#.*<sparkle:version>([0-9]+)</sparkle:version>.*#\1#p' "$OUT_DIR/appcast.xml" | head -1)"
  if [ -n "$PREV_APPCAST_BUILD" ] && [ "$BUILD" -le "$PREV_APPCAST_BUILD" ]; then
    echo "build $BUILD must be greater than the previous appcast build $PREV_APPCAST_BUILD" >&2
    exit 1
  fi
fi

[ -f "$NOTES" ] || { echo "missing release notes: $NOTES" >&2; exit 1; }
[ -r "$KEY_FILE" ] || {
  echo "missing Sparkle signing key: $KEY_FILE (set LAUNCHDOCK_SPARKLE_KEY_FILE)" >&2
  exit 1
}

# Build the app with the requested marketing version and Sparkle build number.
LAUNCHDOCK_VERSION="$VERSION" LAUNCHDOCK_BUILD="$BUILD" bash scripts/build_app.sh
APP="$ROOT/dist/LaunchDock.app"

# Release artifacts must keep one TCC identity across updates: reject ad-hoc/cdhash builds.
RELEASE_DR="$(codesign -d -r- "$APP" 2>&1 || true)"
if printf '%s\n' "$RELEASE_DR" | grep -q 'cdhash' \
   || ! printf '%s\n' "$RELEASE_DR" | grep -q 'identifier "com.launchdock.app"' \
   || ! printf '%s\n' "$RELEASE_DR" | grep -Eq 'certificate leaf|anchor apple'; then
  echo "release FAIL: app is not signed with a stable certificate identity:" >&2
  printf '%s\n' "$RELEASE_DR" >&2
  exit 1
fi
echo "Release signing requirement: $(printf '%s\n' "$RELEASE_DR" | grep -E 'designated =>' | head -1 | sed 's/^[#[:space:]]*//')"

GENERATE_APPCAST="$(find "$ROOT/.build/artifacts" -type f -path '*/Sparkle/bin/generate_appcast' 2>/dev/null | head -1)"
[ -n "$GENERATE_APPCAST" ] || { echo "missing Sparkle generate_appcast under .build/artifacts" >&2; exit 1; }

# Stage everything in a clean directory so the feed only lists this release and a failed
# verification never leaves a half-published archive in artifacts/releases.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/launchdock-release.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

ditto -c -k --sequesterRsrc --keepParent "$APP" "$STAGE/$ZIP_NAME"
cp "$NOTES" "$STAGE/${ZIP_NAME%.zip}.md"

"$GENERATE_APPCAST" \
  --ed-key-file "$KEY_FILE" \
  --download-url-prefix "$DOWNLOAD_PREFIX" \
  --embed-release-notes \
  --link "$REPO_URL" \
  "$STAGE"
[ -f "$STAGE/appcast.xml" ] || { echo "generate_appcast did not produce appcast.xml" >&2; exit 1; }

# Failure here means the app's embedded public key, version, download URL or signature is wrong.
swift "$ROOT/scripts/verify_update.swift" "$APP" "$KEY_FILE" "$STAGE/appcast.xml" "$STAGE/$ZIP_NAME" "$VERSION" "$BUILD"

cp "$STAGE/$ZIP_NAME" "$ZIP"
cp "$STAGE/appcast.xml" "$OUT_DIR/appcast.xml"
( cd "$OUT_DIR" && shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256" )

echo
echo "Release artifacts ready:"
echo "  $ZIP"
echo "  $ZIP.sha256"
echo "  $OUT_DIR/appcast.xml"
echo "  $(cat "$OUT_DIR/$ZIP_NAME.sha256")"
echo
cat <<EOF
Publish as a draft, then publish with latest (every latest release must include appcast.xml):
  gh release create v${VERSION} --draft --title "LaunchDock v${VERSION}" --notes-file "$NOTES" \\
    "$ZIP" "$ZIP.sha256" "$OUT_DIR/appcast.xml"
  gh release edit v${VERSION} --draft=false --latest
EOF
