#!/usr/bin/env bash
# Create a stable self-signed code-signing identity so macOS Keychain and notification
# permissions remain bound to the same Sentinel app identity across local rebuilds.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CN="Sentinel Self-Signed"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$CN\""; then
    echo "Identity '$CN' already exists — nothing to do."
    exit 0
fi

TMP_DIR="$(mktemp -d)"
chmod 700 "$TMP_DIR"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS_FILE="$TMP_DIR/pass"
printf 'sentinel\n' > "$PASS_FILE"
chmod 600 "$PASS_FILE"

echo "== Generating self-signed code-signing certificate (10y) =="
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$TMP_DIR/key.pem" -out "$TMP_DIR/cert.pem" \
    -subj "/CN=$CN" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning"

PKCS12_ARGS=(-export -out "$TMP_DIR/id.p12" -inkey "$TMP_DIR/key.pem" -in "$TMP_DIR/cert.pem" -passout "file:$PASS_FILE")
# OpenSSL 3 defaults are rejected by macOS security import; LibreSSL does not accept -legacy.
if openssl pkcs12 -help 2>&1 | grep -q -- '-legacy'; then
    PKCS12_ARGS=(-legacy "${PKCS12_ARGS[@]}")
fi
openssl pkcs12 "${PKCS12_ARGS[@]}"

echo "== Importing into login keychain =="
security import "$TMP_DIR/id.p12" -k "$KEYCHAIN" -P "$(cat "$PASS_FILE")" -T /usr/bin/codesign

echo "== Trusting certificate for code signing =="
security add-trusted-cert -r trustAsRoot -p codeSign -k "$KEYCHAIN" "$TMP_DIR/cert.pem" || \
    echo "  (warning: trust setting skipped — codesign may still work)"

echo "== Created identity =="
security find-identity -p codesigning | grep -F "\"$CN\"" || { echo "FAILED: identity missing"; exit 1; }
echo
echo "Next: run $ROOT_DIR/scripts/install.sh to sign and install Sentinel with this identity."
