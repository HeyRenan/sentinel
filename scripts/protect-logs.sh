#!/usr/bin/env bash
# Protect Sentinel text logs with BSD sappnd (append-only). Run with sudo.
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Run with sudo: sudo $0"
    exit 1
fi

TARGET_USER="${SUDO_USER:-$USER}"
if [[ ! "$TARGET_USER" =~ ^[a-zA-Z0-9._-]+$ ]]; then
    echo "Invalid username: $TARGET_USER" >&2
    exit 1
fi

TARGET_GROUP="$(id -gn "$TARGET_USER")"
TARGET_HOME="$(dscl . -read "/Users/$TARGET_USER" NFSHomeDirectory 2>/dev/null | sed -n 's/^NFSHomeDirectory: //p')"
if [[ -z "$TARGET_HOME" || ! -d "$TARGET_HOME" ]]; then
    echo "Could not resolve home directory for $TARGET_USER" >&2
    exit 1
fi

RUNTIME_DIR="$TARGET_HOME/Library/Application Support/Sentinel"
DATA_DIR="$RUNTIME_DIR/data"

for dir in "$RUNTIME_DIR" "$DATA_DIR"; do
    if [[ -L "$dir" ]]; then
        echo "Refusing symlink directory: $dir" >&2
        exit 1
    fi
done

mkdir -p "$DATA_DIR"
chown "$TARGET_USER:$TARGET_GROUP" "$RUNTIME_DIR" "$DATA_DIR"
chmod 700 "$RUNTIME_DIR" "$DATA_DIR"

APPEND_ONLY=(sentinel.jsonl sentinel.log)

echo "== Protecting logs in $DATA_DIR =="
for file in "${APPEND_ONLY[@]}"; do
    path="$DATA_DIR/$file"
    if [[ -L "$path" ]]; then
        echo "Refusing symlink file: $path" >&2
        exit 1
    fi
    touch "$path"
    chown "$TARGET_USER:$TARGET_GROUP" "$path"
    chmod 600 "$path"
    chflags sappnd "$path"
    echo "  ok: $file ($(ls -lO "$path" | awk '{print $5}'))"
done

echo
echo "Protected. Logs are now append-only; clearing requires Recovery Mode: chflags nosappnd <file>"
