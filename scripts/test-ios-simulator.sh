#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-Debug}"
BUILD_ROOT="${BUILD_ROOT:-$ROOT/build/ios-simulator-test}"
DERIVED_DATA="$BUILD_ROOT/DerivedData"
PRODUCTS="$DERIVED_DATA/Build/Products/$CONFIGURATION-iphonesimulator"
APP_PRODUCT="$PRODUCTS/HOMEos.app"
OUT_FILE="$BUILD_ROOT/simulator-stdout.log"
ERR_FILE="$BUILD_ROOT/simulator-stderr.log"

for command_name in xcodebuild xcrun plutil otool python3; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "error: required command not found: $command_name" >&2
        exit 1
    fi
done

DEVICE_UDID="${SIMULATOR_DEVICE:-}"
if [[ -z "$DEVICE_UDID" ]]; then
    DEVICE_UDID="$(python3 "$ROOT/scripts/select-ipad-simulator.py")"
fi

ARCH="$(uname -m)"
rm -f "$OUT_FILE" "$ERR_FILE"
mkdir -p "$DERIVED_DATA"

xcodebuild \
    -project "$ROOT/HOMEos.xcodeproj" \
    -scheme HOMEos \
    -configuration "$CONFIGURATION" \
    -destination "platform=iOS Simulator,id=$DEVICE_UDID" \
    -derivedDataPath "$DERIVED_DATA" \
    build \
    CODE_SIGNING_ALLOWED=NO \
    ENABLE_CODE_COVERAGE=NO \
    SWIFT_ENABLE_COVERAGE=NO \
    ARCHS="$ARCH" \
    ONLY_ACTIVE_ARCH=YES

if [[ ! -d "$APP_PRODUCT" ]]; then
    echo "error: expected simulator app product is missing: $APP_PRODUCT" >&2
    exit 1
fi
plutil -lint "$APP_PRODUCT/Info.plist" >/dev/null
if ! otool -l "$APP_PRODUCT/HOMEos" | grep -q '__entitlements'; then
    echo "error: simulator executable is missing the linker-embedded __entitlements section" >&2
    exit 1
fi

xcrun simctl boot "$DEVICE_UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$DEVICE_UDID" -b >/dev/null
xcrun simctl uninstall "$DEVICE_UDID" com.riyud1.homeos >/dev/null 2>&1 || true
xcrun simctl install "$DEVICE_UDID" "$APP_PRODUCT"

DATA_CONTAINER="$(xcrun simctl get_app_container "$DEVICE_UDID" com.riyud1.homeos data 2>/dev/null || true)"
RESULT_FILE=""
if [[ -n "$DATA_CONTAINER" ]]; then
    RESULT_FILE="$DATA_CONTAINER/Documents/self-test-result.txt"
    rm -f "$RESULT_FILE"
fi

set +e
xcrun simctl launch \
    --terminate-running-process \
    --stdout="$OUT_FILE" \
    --stderr="$ERR_FILE" \
    "$DEVICE_UDID" \
    com.riyud1.homeos \
    --self-test-and-exit
LAUNCH_STATUS=$?
set -e

if [[ $LAUNCH_STATUS -ne 0 ]]; then
    cat "$OUT_FILE" 2>/dev/null || true
    cat "$ERR_FILE" >&2 2>/dev/null || true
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

if [[ -s "$OUT_FILE" ]]; then
    cat "$OUT_FILE"
fi
if [[ -s "$ERR_FILE" ]]; then
    cat "$ERR_FILE" >&2
fi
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
