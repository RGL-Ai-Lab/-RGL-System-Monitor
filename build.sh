#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo "Apple Silicon macOS required" >&2; exit 1; }
SWIFTC="${SWIFTC:-$(xcrun --find swiftc)}"
SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
TMP="$(mktemp -d /tmp/rgl-build.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
APP="$TMP/RGL System Monitor.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
/bin/cp -X Resources/Info.plist "$APP/Contents/Info.plist"
"$SWIFTC" -O -sdk "$SDKROOT" -target arm64-apple-macos14.0 "Sources/Monitor.swift" -o "$APP/Contents/MacOS/RGLSystemMonitor"
/usr/bin/codesign --force --sign - "$APP"
/usr/bin/codesign --verify --strict "$APP"
mkdir -p build
DEST="$PWD/build/RGL System Monitor.app"
if [[ -e "$DEST" || -L "$DEST" ]]; then
  [[ -d "$DEST" && ! -L "$DEST" ]] || exit 1
  [[ "$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$DEST/Contents/Info.plist")" == "lab.rgl.opensource.system-monitor" ]] || exit 1
  /bin/rm -rf -- "$DEST"
fi
/usr/bin/ditto --noextattr --norsrc "$APP" "$DEST"
/usr/bin/codesign --verify --strict "$DEST"
echo "Built: $DEST"
