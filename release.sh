#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
mkdir -p dist
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "build/RGL System Monitor.app" "dist/RGL-System-Monitor-1.0.0-arm64.zip"
(cd dist && /usr/bin/shasum -a 256 "RGL-System-Monitor-1.0.0-arm64.zip" > SHA256SUMS.txt)
