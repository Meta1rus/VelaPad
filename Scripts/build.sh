#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin="$(swift build -c release --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d "$PWD/.build/package.XXXXXX")"
app="$stage/VelaPad.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/VelaPad" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/"
swift Scripts/icon.swift "$stage/VelaPad.iconset"
iconutil -c icns "$stage/VelaPad.iconset" -o "$app/Contents/Resources/VelaPad.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
if [[ -e dist/VelaPad.app ]]; then
    mv dist/VelaPad.app "$stage/previous.app"
fi
mv "$app" dist/VelaPad.app
echo "$PWD/dist/VelaPad.app"
