#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="Build/流向.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc icon.swift Sources/Bolt.swift -o Build/icon
Build/icon Build/Flow.iconset
iconutil -c icns Build/Flow.iconset -o "$app/Contents/Resources/Flow.icns"
cp Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx15.0" Sources/*.swift -o "$app/Contents/MacOS/Flow"
codesign -f -s - "$app"
codesign --verify --strict "$app"
