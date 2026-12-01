#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./scripts/toolchain.sh
case "${1:-}" in
    device) output=.private/ios-project; sdk=iphoneos; arch=arm64 ;;
    simulator) output=.private/simulator-project; sdk=iphonesimulator; arch="$(uname -m)" ;;
    *) echo 'Usage: scripts/generate-xcode.sh device|simulator' >&2; exit 2 ;;
esac
xcodebuild -version
if [ ! -f .private/references/golden-gate/LICENSE ]; then
    echo 'Run ./scripts/prepare-native.sh first.' >&2
    exit 1
fi
"$cmake_bin" -S App -B "$output" -G Xcode \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
    "-DCMAKE_OSX_SYSROOT=$sdk" "-DCMAKE_OSX_ARCHITECTURES=$arch" \
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
    "-DAIR_BUNDLE_ID=${AIR_BUNDLE_ID:-com.airpulse.airhaptics}" "-DAIR_DEVELOPMENT_TEAM=${AIR_DEVELOPMENT_TEAM:-}"
