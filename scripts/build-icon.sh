#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/sentinel-icon.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

SWIFT_FLAGS=()
if [[ -n "${SWIFT_MODULE_CACHE:-}" ]]; then
    mkdir -p "$SWIFT_MODULE_CACHE"
    SWIFT_FLAGS+=(-module-cache-path "$SWIFT_MODULE_CACHE")
fi

mkdir -p "$ROOT_DIR/assets"
ICONSET="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"

swiftc "${SWIFT_FLAGS[@]}" "$ROOT_DIR/app/makeicon.swift" -O -o "$TMP_DIR/makeicon"
if [[ -f "$ROOT_DIR/assets/AppIcon-source.png" ]]; then
    "$TMP_DIR/makeicon" "$TMP_DIR/AppIcon-1024.png" "$ROOT_DIR/assets/AppIcon-source.png"
else
    "$TMP_DIR/makeicon" "$TMP_DIR/AppIcon-1024.png"
fi

for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$TMP_DIR/AppIcon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$TMP_DIR/AppIcon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$ROOT_DIR/assets/AppIcon.icns"
echo "OK -> $ROOT_DIR/assets/AppIcon.icns"
