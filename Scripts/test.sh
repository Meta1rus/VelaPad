#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun clang -I Sources/TrackpadBridge/include -framework CoreFoundation \
    Tests/TrackpadBridgeChecks/main.c -o .build/SurfaceTests
.build/SurfaceTests
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [[ -f "$plugins/libTestingMacros.dylib" ]]; then
    swift test --disable-xctest -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"
else
    swift test "$@"
fi
