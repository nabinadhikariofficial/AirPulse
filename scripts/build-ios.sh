#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
: "${AIR_DEVELOPMENT_TEAM:?Set AIR_DEVELOPMENT_TEAM to your Xcode team identifier}"
./scripts/generate-xcode.sh device
xcodebuild -project .private/ios-project/AirHaptics.xcodeproj \
    -scheme AirHaptics -configuration Debug -sdk iphoneos \
    -destination 'generic/platform=iOS' -allowProvisioningUpdates build
