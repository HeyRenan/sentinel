#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
  echo "Do not run install.sh as root/sudo." >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RUNTIME="$HOME/Library/Application Support/Sentinel"
DATA="$RUNTIME/data"
LAUNCH_AGENTS="$HOME/Library/LaunchAgents"
APPS_DIR="$HOME/Applications"
APP_DST="$APPS_DIR/Sentinel.app"
UID_NUM="$(id -u)"

"$ROOT_DIR/scripts/build-ui.sh"

mkdir -p "$DATA/evidencias" "$LAUNCH_AGENTS" "$APPS_DIR"
chmod 700 "$RUNTIME" "$DATA" "$DATA/evidencias"

stop_agent() {
  local label="$1"
  launchctl bootout "gui/$UID_NUM/$label" 2>/dev/null || true
  for _ in $(seq 1 25); do
    if ! launchctl print "gui/$UID_NUM/$label" >/dev/null 2>&1; then
      break
    fi
    sleep 0.2
  done
}

# Stop any running Sentinel agent before replacing the bundle.
stop_agent "com.sentinel.ui"
stop_agent "com.sentinel.agent"
rm -f "$LAUNCH_AGENTS/com.sentinel.agent.plist" "$RUNTIME"/*.py "$RUNTIME/VERSION"

rm -rf "$APP_DST"
ditto "$ROOT_DIR/Sentinel.app" "$APP_DST"
rm -rf "$ROOT_DIR/Sentinel.app"

UI_PLIST="$LAUNCH_AGENTS/com.sentinel.ui.plist"
APP_BIN="$APP_DST/Contents/MacOS/Sentinel"

xml_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&apos;/g"
}

ESC_BIN="$(xml_escape "$APP_BIN")"
ESC_DATA="$(xml_escape "$DATA")"

sed \
  -e "s|{{APP_BIN}}|$ESC_BIN|g" \
  -e "s|{{DATA_DIR}}|$ESC_DATA|g" \
  "$ROOT_DIR/launchd/com.sentinel.ui.plist.tmpl" > "$UI_PLIST"

/usr/bin/plutil -lint "$UI_PLIST" >/dev/null

if ! launchctl bootstrap "gui/$UID_NUM" "$UI_PLIST" 2>/dev/null; then
  sleep 1
  launchctl bootstrap "gui/$UID_NUM" "$UI_PLIST"
fi
launchctl kickstart -k "gui/$UID_NUM/com.sentinel.ui"

echo "Installed at $APP_DST (single native process)."
