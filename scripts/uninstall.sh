#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
  echo "Do not run uninstall.sh as root/sudo." >&2
  exit 1
fi

PURGE_DATA=0
if [ "${1:-}" = "--purge-data" ]; then
  PURGE_DATA=1
fi

UID_NUM="$(id -u)"
RUNTIME="$HOME/Library/Application Support/Sentinel"
LAUNCH_AGENTS="$HOME/Library/LaunchAgents"
APP_DST="$HOME/Applications/Sentinel.app"

for label in com.sentinel.agent com.sentinel.ui; do
  launchctl bootout "gui/$UID_NUM/$label" 2>/dev/null || true
  rm -f "$LAUNCH_AGENTS/$label.plist"
done

rm -rf "$APP_DST"
rm -f "$RUNTIME"/*.py "$RUNTIME/VERSION"

if [ "$PURGE_DATA" -eq 1 ]; then
  if rm -rf "$RUNTIME" 2>/dev/null; then
    echo "Sentinel removed (including data)."
  else
    echo "Sentinel removed, but append-only (sappnd) logs remain in $RUNTIME/data (remove in Recovery Mode with chflags nosappnd)."
  fi
else
  echo "Sentinel uninstalled. Data preserved in $RUNTIME/data (use --purge-data to remove)."
fi

if [ -f /Library/LaunchDaemons/com.sentinel.netcap.plist ]; then
  echo "Warning: legacy root LaunchDaemon detected in /Library/LaunchDaemons."
  echo "To remove it: sudo launchctl bootout system/com.sentinel.netcap; sudo rm -rf /Library/LaunchDaemons/com.sentinel.netcap.plist \"/Library/Application Support/Sentinel/libexec\" /Library/Logs/Sentinel"
fi
