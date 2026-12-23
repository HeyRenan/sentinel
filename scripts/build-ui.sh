#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT_DIR/Sentinel.app"
VERSION="$(tr -d ' \n' < "$ROOT_DIR/VERSION")"
MOD_CACHE="${SWIFT_MODULE_CACHE:-$ROOT_DIR/.tmp/swift-module-cache}"
SIGN_IDENTITY="${SENTINEL_SIGN_IDENTITY:-Sentinel Self-Signed}"
KEYCHAIN="${SENTINEL_SIGN_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"

/usr/bin/plutil -lint "$ROOT_DIR/app/Info.plist" >/dev/null

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$MOD_CACHE"

cp "$ROOT_DIR/app/Info.plist" "$APP/Contents/Info.plist"
BUILD_VERSION="${VERSION%%-*}"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_VERSION" "$APP/Contents/Info.plist"

if [ -f "$ROOT_DIR/assets/AppIcon.icns" ]; then
  cp "$ROOT_DIR/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

cp "$ROOT_DIR/launchd/com.sentinel.ui.plist.tmpl" "$APP/Contents/Resources/"
cp "$ROOT_DIR/VERSION" "$APP/Contents/Resources/VERSION"

SOURCES=()
while IFS= read -r src; do
  SOURCES+=("$src")
done < <(find "$ROOT_DIR/app/Sources" -name '*.swift' | sort)

if [ "${#SOURCES[@]}" -eq 0 ]; then
  echo "No Swift source files found in app/Sources" >&2
  exit 1
fi

swiftc -O -parse-as-library -warnings-as-errors \
  -module-cache-path "$MOD_CACHE" \
  "${SOURCES[@]}" \
  -o "$APP/Contents/MacOS/Sentinel" \
  -framework SwiftUI \
  -framework AppKit \
  -framework LocalAuthentication \
  -framework CryptoKit \
  -framework Security \
  -framework UserNotifications

resolve_cert_hash() {
  local flags="$1"
  security find-identity $flags -p codesigning 2>/dev/null \
    | awk -v id="$SIGN_IDENTITY" 'index($0, "\"" id "\"") > 0 && $2 ~ /^[0-9A-Fa-f]{40}$/ { print $2; exit }'
}

CERT_HASH="$(resolve_cert_hash "-v")"
if [ -z "$CERT_HASH" ]; then
  CERT_HASH="$(resolve_cert_hash "")"
fi

if [ -n "$CERT_HASH" ]; then
  SIGN_ARGS=(--force --sign "$CERT_HASH")
  if [ -f "$KEYCHAIN" ]; then
    SIGN_ARGS+=(--keychain "$KEYCHAIN")
  fi
  if codesign "${SIGN_ARGS[@]}" "$APP" 2>/dev/null; then
    echo "Signed with $SIGN_IDENTITY ($CERT_HASH)"
  else
    codesign --force --sign - "$APP"
    echo "Warning: keychain unavailable for $SIGN_IDENTITY; signed ad-hoc"
  fi
else
  codesign --force --sign - "$APP"
  echo "Signed ad-hoc (no persistent signing identity in keychain)"
fi

echo "Build complete: $APP (v$VERSION)"
