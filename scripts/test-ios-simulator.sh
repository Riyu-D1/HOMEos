#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_ROOT="${BUILD_ROOT:-$ROOT/build/ios-simulator-test}"
DERIVED_DATA="$BUILD_ROOT/DerivedData"
PRODUCTS="$DERIVED_DATA/Build/Products/Debug-iphonesimulator"
APP_ROOT="$BUILD_ROOT/HOMEos.app"
OUT_FILE="$BUILD_ROOT/simulator-stdout.log"
ERR_FILE="$BUILD_ROOT/simulator-stderr.log"

for command_name in xcodebuild xcrun plutil python3; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "error: required command not found: $command_name" >&2
        exit 1
    fi
done

DEVICE_UDID="${SIMULATOR_DEVICE:-}"
if [[ -z "$DEVICE_UDID" ]]; then
    DEVICE_UDID="$(python3 - <<'PY'
import json
import subprocess

data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
for runtime, devices in sorted(data.get("devices", {}).items()):
    for device in devices:
        if device.get("isAvailable") and "iPad" in device.get("name", ""):
            print(device["udid"])
            raise SystemExit
raise SystemExit("error: no available iPad simulator found")
PY
)"
fi

ARCH="$(uname -m)"
TARGET="$ARCH-apple-ios15.0-simulator"

rm -rf "$APP_ROOT" "$OUT_FILE" "$ERR_FILE"
mkdir -p "$APP_ROOT" "$DERIVED_DATA"

xcodebuild \
    -scheme HOMEos-Package \
    -configuration Debug \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$DERIVED_DATA" \
    build \
    CODE_SIGNING_ALLOWED=NO \
    ENABLE_CODE_COVERAGE=NO \
    SWIFT_ENABLE_COVERAGE=NO \
    ARCHS="$ARCH" \
    ONLY_ACTIVE_ARCH=YES

HOME_CORE_OBJECT="$PRODUCTS/HomeCore.o"
GRDB_OBJECT="$PRODUCTS/GRDB.o"
BIGINT_OBJECT="$PRODUCTS/BigInt.o"
GRDB_MODULEMAP="$DERIVED_DATA/SourcePackages/checkouts/GRDB.swift/Sources/GRDBSQLite/module.modulemap"
for required_file in "$HOME_CORE_OBJECT" "$GRDB_OBJECT" "$BIGINT_OBJECT" "$GRDB_MODULEMAP"; do
    if [[ ! -f "$required_file" ]]; then
        echo "error: expected simulator build product is missing: $required_file" >&2
        exit 1
    fi
done

SDK_PATH="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc \
    -O \
    -swift-version 5 \
    -target "$TARGET" \
    -sdk "$SDK_PATH" \
    -I "$PRODUCTS" \
    -Xcc -fmodule-map-file="$GRDB_MODULEMAP" \
    "$ROOT/AppShell/main.swift" \
    "$HOME_CORE_OBJECT" \
    "$GRDB_OBJECT" \
    "$BIGINT_OBJECT" \
    -lsqlite3 \
    -framework UIKit \
    -framework Foundation \
    -framework Security \
    -framework Network \
    -framework CryptoKit \
    -Xlinker -sectcreate \
    -Xlinker __TEXT \
    -Xlinker __entitlements \
    -Xlinker "$ROOT/AppShell/SimulatedEntitlements.xcent" \
    -o "$APP_ROOT/HOMEos"

cp "$ROOT/AppShell/Info.plist" "$APP_ROOT/Info.plist"
if [[ -d "$PRODUCTS/GRDB_GRDB.bundle" ]]; then
    cp -R "$PRODUCTS/GRDB_GRDB.bundle" "$APP_ROOT/GRDB_GRDB.bundle"
fi
plutil -lint "$APP_ROOT/Info.plist" >/dev/null

xcrun simctl boot "$DEVICE_UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$DEVICE_UDID" -b >/dev/null
xcrun simctl uninstall "$DEVICE_UDID" com.riyud1.homeos >/dev/null 2>&1 || true
xcrun simctl install "$DEVICE_UDID" "$APP_ROOT"

DATA_CONTAINER="$(xcrun simctl get_app_container "$DEVICE_UDID" com.riyud1.homeos data 2>/dev/null || true)"
RESULT_FILE=""
if [[ -n "$DATA_CONTAINER" ]]; then
    RESULT_FILE="$DATA_CONTAINER/Documents/self-test-result.txt"
    rm -f "$RESULT_FILE"
fi

set +e
xcrun simctl launch \
    --terminate-running-process \
    "$DEVICE_UDID" \
    com.riyud1.homeos \
    --self-test-and-exit \
    >"$OUT_FILE" 2>"$ERR_FILE"
LAUNCH_STATUS=$?
set -e

cat "$OUT_FILE"
if [[ -s "$ERR_FILE" ]]; then
    cat "$ERR_FILE" >&2
fi
if [[ $LAUNCH_STATUS -ne 0 ]]; then
    echo "error: simulator app did not launch" >&2
    exit 1
fi
if [[ -z "$RESULT_FILE" ]]; then
    echo "error: simulator application data container is unavailable" >&2
    exit 1
fi

RESULT_SEEN=false
for _ in $(seq 1 90); do
    if [[ -f "$RESULT_FILE" ]] && grep -Eq 'HOMEOS_SIMULATOR_TEST: (PASS|FAIL)' "$RESULT_FILE"; then
        RESULT_SEEN=true
        break
    fi
    sleep 0.5
done

if [[ -f "$RESULT_FILE" ]]; then
    cat "$RESULT_FILE"
    printf '\n'
fi
xcrun simctl terminate "$DEVICE_UDID" com.riyud1.homeos >/dev/null 2>&1 || true
if [[ "$RESULT_SEEN" == false ]]; then
    echo "error: simulator HomeCore/Keychain/Security smoke test timed out" >&2
    exit 1
fi
if ! grep -q 'HOMEOS_SIMULATOR_TEST: PASS' "$RESULT_FILE"; then
    echo "error: simulator HomeCore/Keychain/Security smoke test did not pass" >&2
    exit 1
fi

printf 'iOS simulator smoke test passed on device %s\n' "$DEVICE_UDID"
