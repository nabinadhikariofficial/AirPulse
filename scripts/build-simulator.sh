#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
./scripts/generate-xcode.sh simulator
xcodebuild -project .private/simulator-project/AirHaptics.xcodeproj \
    -scheme AirHaptics -configuration Debug -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
