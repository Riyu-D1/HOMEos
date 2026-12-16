#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-Release}"
BUILD_ROOT="${BUILD_ROOT:-$ROOT/build/unsigned-ipa}"
case "$BUILD_ROOT" in
    /*) ;;
    *) BUILD_ROOT="$PWD/${BUILD_ROOT#./}" ;;
esac
DERIVED_DATA="$BUILD_ROOT/DerivedData"
PRODUCTS="$DERIVED_DATA/Build/Products/$CONFIGURATION-iphoneos"
APP_PRODUCT="$PRODUCTS/HOMEos.app"
APP_ROOT="$BUILD_ROOT/Payload/HOMEos.app"
IPA_PATH="${IPA_PATH:-$BUILD_ROOT/HOMEos-unsigned.ipa}"
case "$IPA_PATH" in
    /*) ;;
    *) IPA_PATH="$BUILD_ROOT/$IPA_PATH" ;;
esac

for command_name in xcodebuild xcrun zip plutil lipo otool python3 codesign; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "error: required command not found: $command_name" >&2
        exit 1
    fi
done

if [[ -d "$IPA_PATH" ]]; then
    echo "error: IPA output path is an existing directory: $IPA_PATH" >&2
    exit 1
fi
case "$BUILD_ROOT" in
    ""|"/"|"$HOME"|"$ROOT")
        echo "error: refusing unsafe BUILD_ROOT: $BUILD_ROOT" >&2
        exit 1
        ;;
esac
rm -rf "$BUILD_ROOT/Payload"
rm -f "$IPA_PATH"
mkdir -p "$BUILD_ROOT/Payload" "$DERIVED_DATA" "$(dirname "$IPA_PATH")"

xcodebuild \
    -project "$ROOT/HOMEos.xcodeproj" \
    -scheme HOMEos \
    -configuration "$CONFIGURATION" \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED_DATA" \
    build \
    CODE_SIGNING_ALLOWED=NO \
    ENABLE_CODE_COVERAGE=NO \
    SWIFT_ENABLE_COVERAGE=NO

if [[ ! -d "$APP_PRODUCT" ]]; then
    echo "error: expected iOS app product is missing: $APP_PRODUCT" >&2
    exit 1
fi
cp -R "$APP_PRODUCT" "$APP_ROOT"

plutil -lint "$APP_ROOT/Info.plist" >/dev/null
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$APP_ROOT/Info.plist")" != "15.0" ]]; then
    echo "error: Info.plist MinimumOSVersion is not 15.0" >&2
    exit 1
fi
LIPO_INFO="$(lipo -info "$APP_ROOT/HOMEos")"
if [[ "$LIPO_INFO" != *arm64* ]]; then
    echo "error: packaged executable is not an arm64 binary" >&2
    exit 1
fi
LOAD_COMMANDS="$(otool -l "$APP_ROOT/HOMEos")"
if [[ "$LOAD_COMMANDS" != *"minos 15.0"* ]]; then
    echo "error: packaged executable does not target iOS 15.0" >&2
    exit 1
fi
# Nested frameworks (WebRTC) must be ad-hoc signed before the outer app.
if [[ -d "$APP_ROOT/Frameworks" ]]; then
    for framework in "$APP_ROOT"/Frameworks/*.framework; do
        [[ -e "$framework" ]] || continue
        codesign --force --sign - --timestamp=none "$framework"
    done
fi
if [[ ! -x "$APP_ROOT/Frameworks/WebRTC.framework/WebRTC" ]]; then
    echo "error: packaged app does not embed WebRTC.framework" >&2
    exit 1
fi
codesign \
    --force \
    --sign - \
    --entitlements "$ROOT/App/Resources/TrollStoreEntitlements.plist" \
    --timestamp=none \
    "$APP_ROOT"
SIGNATURE_INFO="$(codesign -dv "$APP_ROOT" 2>&1)"
if [[ "$SIGNATURE_INFO" != *"Signature=adhoc"* ]]; then
    echo "error: packaged app is not ad-hoc signed" >&2
    printf '%s\n' "$SIGNATURE_INFO" >&2
    exit 1
fi
if ! codesign --verify --deep --strict "$APP_ROOT" 2>/dev/null; then
    echo "error: packaged app or a nested framework fails strict signature verification" >&2
    exit 1
fi
ENTITLEMENTS_INFO="$(codesign -dv --entitlements - "$APP_ROOT" 2>&1)"
if [[ "$ENTITLEMENTS_INFO" != *"TROLLTROLL.com.riyud1.homeos"* ]]; then
    echo "error: packaged app does not contain the TrollStore keychain entitlement" >&2
    printf '%s\n' "$ENTITLEMENTS_INFO" >&2
    exit 1
fi

(
    cd "$BUILD_ROOT"
    zip -qry "$IPA_PATH" Payload
)
python3 - "$IPA_PATH" <<'PY'
import sys
import zipfile

path = sys.argv[1]
with zipfile.ZipFile(path) as archive:
    bad = archive.testzip()
    if bad is not None:
        raise SystemExit(f"error: corrupt IPA member: {bad}")
    names = set(archive.namelist())
    required = {"Payload/HOMEos.app/HOMEos", "Payload/HOMEos.app/Info.plist"}
    missing = required - names
    if missing:
        raise SystemExit(f"error: IPA is missing required members: {sorted(missing)}")
PY

printf 'built unsigned IPA: %s\n' "$IPA_PATH"
