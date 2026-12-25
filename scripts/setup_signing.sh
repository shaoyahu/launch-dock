#!/bin/bash
set -euo pipefail

# One-time setup for LaunchDock's fixed self-signed code-signing identity.
#
# macOS TCC identifies an app by its code signature's designated requirement.
# Ad-hoc signatures use a cdhash, so every rebuild looks like a new app and
# Accessibility has to be granted again. A certificate-signed app gets a
# requirement anchored to identifier + certificate instead, so the same grant
# survives rebuilds and updates as long as the certificate never changes.
#
# This script creates a dedicated keychain (not the login keychain) holding one
# long-lived self-signed code-signing certificate. It refuses to overwrite an
# existing keychain so the identity cannot be rotated accidentally.
#
# Backup ~/.config/launchdock/signing/ offline. Losing the keychain or its
# password means the next certificate will have a new designated requirement
# and every user will have to grant Accessibility again.

SIGNING_DIR="${LAUNCHDOCK_SIGNING_DIR:-$HOME/.config/launchdock/signing}"
SIGN_ID="${LAUNCHDOCK_SIGN_IDENTITY:-LaunchDock Signing}"
KEYCHAIN="$SIGNING_DIR/LaunchDockSigning.keychain-db"
PASS_FILE="$SIGNING_DIR/LaunchDockSigning.pass"
CERT_PEM="$SIGNING_DIR/LaunchDockSigning.cert.pem"
OPENSSL="${LAUNCHDOCK_OPENSSL:-/usr/bin/openssl}"

fail() {
  echo "setup_signing FAIL: $*" >&2
  exit 1
}

[ "$SIGN_ID" != "-" ] || fail "LAUNCHDOCK_SIGN_IDENTITY=- is ad-hoc; choose a certificate name"
[ -x "$OPENSSL" ] || fail "openssl not found at $OPENSSL (set LAUNCHDOCK_OPENSSL)"
command -v security >/dev/null 2>&1 || fail "macOS security tool not found"
command -v python3 >/dev/null 2>&1 || fail "python3 needed to generate a random keychain password"

umask 077
mkdir -p "$SIGNING_DIR"
chmod 700 "$SIGNING_DIR"

if [ -f "$KEYCHAIN" ]; then
  [ -r "$PASS_FILE" ] || fail "keychain exists but password file is missing: $PASS_FILE"
  KC_PASS="$(cat "$PASS_FILE")"
  security unlock-keychain -p "$KC_PASS" "$KEYCHAIN" >/dev/null 2>&1 \
    || fail "cannot unlock existing signing keychain: $KEYCHAIN"
  if ! security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -Fq "\"$SIGN_ID\""; then
    fail "existing keychain has no identity \"$SIGN_ID\"; refusing to overwrite or rotate it. Back it up and inspect: $KEYCHAIN"
  fi
  FPR="$(security find-certificate -c "$SIGN_ID" -p "$KEYCHAIN" 2>/dev/null \
    | "$OPENSSL" x509 -noout -fingerprint -sha256 2>/dev/null | sed 's/^.*=//' || true)"
  echo "Fixed signing identity already set up (kept unchanged):"
  echo "  identity:    $SIGN_ID"
  echo "  keychain:    $KEYCHAIN"
  [ -n "$FPR" ] && echo "  certificate: $FPR"
  echo "Do not regenerate this certificate: a new certificate changes LaunchDock's"
  echo "TCC identity and forces every user to grant Accessibility again."
  exit 0
fi

[ ! -e "$PASS_FILE" ] || fail "leftover password file without keychain: $PASS_FILE (inspect and remove manually)"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/launchdock-signing.XXXXXX")"
CREATED_KEYCHAIN=0
cleanup() {
  status=$?
  rm -rf "$TMP"
  if [ "$status" -ne 0 ] && [ "$CREATED_KEYCHAIN" = "1" ]; then
    rm -f "$KEYCHAIN" "$PASS_FILE" "$CERT_PEM"
  fi
}
trap cleanup EXIT

cat > "$TMP/cert.cnf" <<'EOF'
[ req ]
distinguished_name = dn
x509_extensions = v3
prompt = no
[ dn ]
CN = LaunchDock Signing
[ v3 ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = codeSigning
EOF
# Use the configured CN so the generated identity matches LAUNCHDOCK_SIGN_IDENTITY.
python3 - "$TMP/cert.cnf" "$SIGN_ID" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
p.write_text(p.read_text().replace("CN = LaunchDock Signing", "CN = " + sys.argv[2]), encoding="utf-8")
PY

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
  -days 3650 -config "$TMP/cert.cnf" >/dev/null 2>&1 \
  || fail "openssl failed to create the self-signed code-signing certificate"

KC_PASS="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
P12_PASS="$(python3 -c 'import secrets; print(secrets.token_hex(16))')"

"$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$SIGN_ID" -out "$TMP/cert.p12" -passout "pass:$P12_PASS" >/dev/null 2>&1 \
  || fail "openssl failed to package the certificate for the keychain"

security create-keychain -p "$KC_PASS" "$KEYCHAIN"
CREATED_KEYCHAIN=1
security unlock-keychain -p "$KC_PASS" "$KEYCHAIN"
security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$P12_PASS" \
  -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: \
  -s -k "$KC_PASS" "$KEYCHAIN" >/dev/null

security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null \
  | grep -Fq "\"$SIGN_ID\"" \
  || fail "keychain was created but the signing identity is not available"

printf '%s\n' "$KC_PASS" > "$PASS_FILE"
chmod 600 "$PASS_FILE" "$KEYCHAIN"
cp "$TMP/cert.pem" "$CERT_PEM"
chmod 644 "$CERT_PEM"

FPR="$(security find-certificate -c "$SIGN_ID" -p "$KEYCHAIN" 2>/dev/null \
  | "$OPENSSL" x509 -noout -fingerprint -sha256 2>/dev/null | sed 's/^.*=//' || true)"

echo "Fixed signing identity created:"
echo "  identity:    $SIGN_ID"
echo "  keychain:    $KEYCHAIN"
echo "  certificate: $CERT_PEM"
[ -n "$FPR" ] && echo "  SHA-256:     $FPR"
echo
echo "Back up the whole directory offline and keep it private:"
echo "  $SIGNING_DIR"
echo "Do not regenerate the certificate or lose $PASS_FILE: a new certificate"
echo "changes LaunchDock's TCC identity and forces every user to grant Accessibility again."
echo "The certificate is self-signed and not notarized, so Gatekeeper still warns on download."
