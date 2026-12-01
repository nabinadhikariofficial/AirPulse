#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./scripts/toolchain.sh
mkdir -p .private/offline .private/swift-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.private/swift-cache"
out="$PWD/.private/offline"
swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    App/Models.swift App/Proto.swift App/BandMetrics.swift App/DeviceKeys.swift App/Haptics.swift App/Storage.swift \
    tests/AirHapticsTests.swift -o "$out/airhaptics-tests"
"$out/airhaptics-tests"
if ! "$cmake_bin" -S Native -B "$out/native" -DAIR_BUILD_TESTS=ON >"$out/native.log" 2>&1 ||
   ! "$cmake_bin" --build "$out/native" --parallel 4 >>"$out/native.log" 2>&1; then
    tail -80 "$out/native.log" >&2
    exit 1
fi
"$out/native/air-transport-test"
upstream=tests/upstream
swiftc "$upstream/Alarms.swift" "$upstream/BandMetrics.swift" "$upstream/AlarmParserTests.swift" -o "$out/alarm-parser-tests"
"$out/alarm-parser-tests"
swiftc "$upstream/Fitness.swift" "$upstream/Alerts.swift" "$upstream/FitnessTests.swift" -o "$out/fitness-tests"
"$out/fitness-tests"
swiftc "$upstream/Fitness.swift" "$upstream/Alerts.swift" "$upstream/AppStore.swift" "$upstream/StoreTests.swift" -o "$out/store-tests"
"$out/store-tests"
"$python_bin" -m unittest discover -s "$upstream/cases" -q
