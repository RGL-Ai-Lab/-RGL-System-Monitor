#!/bin/bash
set -euo pipefail
APP="$HOME/Applications/RGL System Monitor.app"
ID=lab.rgl.opensource.system-monitor
PLIST="$HOME/Library/LaunchAgents/$ID.plist"
if [[ -e "$APP" ]]; then
  [[ ! -L "$APP" && "$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$APP/Contents/Info.plist")" == "$ID" ]] || { echo "Different app; refusing removal"; exit 1; }
  if pgrep -f "^$APP/Contents/MacOS/RGLSystemMonitor" >/dev/null; then echo "Quit the app first"; exit 1; fi
fi
if [[ -f "$PLIST" && ! -L "$PLIST" ]]; then
  [[ "$(/usr/libexec/PlistBuddy -c "Print Label" "$PLIST")" == "$ID" ]] || exit 1
  /bin/launchctl bootout "gui/$(id -u)/$ID" 2>/dev/null || true
  rm -f "$PLIST"
fi
if [[ -d "$APP" ]]; then
  mkdir -p "$HOME/.Trash"
  mv "$APP" "$HOME/.Trash/RGL System Monitor-$(date +%Y%m%d-%H%M%S).app"
fi
echo "Uninstalled public edition; original RGL apps are untouched."
