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
APP_ROOT="$BUILD_ROOT/Payload/HOMEos.app"
IPA_PATH="${IPA_PATH:-$BUILD_ROOT/HOMEos-unsigned.ipa}"
case "$IPA_PATH" in
    /*) ;;
    *) IPA_PATH="$BUILD_ROOT/$IPA_PATH" ;;
esac

for command_name in xcodebuild xcrun zip plutil lipo python3 codesign; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "error: required command not found: $command_name" >&2
        exit 1
    fi
done

if [[ -d "$IPA_PATH" ]]; then
    echo "error: IPA output path is an existing directory: $IPA_PATH" >&2
    exit 1
fi
rm -rf "$BUILD_ROOT/Payload"
rm -f "$IPA_PATH"
mkdir -p "$APP_ROOT" "$DERIVED_DATA" "$(dirname "$IPA_PATH")"

xcodebuild \
    -scheme HOMEos-Package \
    -configuration "$CONFIGURATION" \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED_DATA" \
    build \
    CODE_SIGNING_ALLOWED=NO \
    ENABLE_CODE_COVERAGE=NO \
    SWIFT_ENABLE_COVERAGE=NO

HOME_CORE_OBJECT="$PRODUCTS/HomeCore.o"
GRDB_OBJECT="$PRODUCTS/GRDB.o"
BIGINT_OBJECT="$PRODUCTS/BigInt.o"
GRDB_MODULEMAP="$DERIVED_DATA/SourcePackages/checkouts/GRDB.swift/Sources/GRDBSQLite/module.modulemap"
for required_file in "$HOME_CORE_OBJECT" "$GRDB_OBJECT" "$BIGINT_OBJECT" "$GRDB_MODULEMAP"; do
    if [[ ! -f "$required_file" ]]; then
        echo "error: expected build product is missing: $required_file" >&2
        exit 1
    fi
done

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos swiftc \
    -O \
    -swift-version 5 \
    -target arm64-apple-ios15.0 \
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
    -o "$APP_ROOT/HOMEos"

cp "$ROOT/AppShell/Info.plist" "$APP_ROOT/Info.plist"
if [[ -d "$PRODUCTS/GRDB_GRDB.bundle" ]]; then
    cp -R "$PRODUCTS/GRDB_GRDB.bundle" "$APP_ROOT/GRDB_GRDB.bundle"
fi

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
codesign \
    --force \
    --sign - \
    --entitlements "$ROOT/AppShell/TrollStoreEntitlements.plist" \
    --timestamp=none \
    "$APP_ROOT"
SIGNATURE_INFO="$(codesign -dv "$APP_ROOT" 2>&1)"
if [[ "$SIGNATURE_INFO" != *"Signature=adhoc"* ]]; then
    echo "error: packaged app is not ad-hoc signed" >&2
    printf '%s\n' "$SIGNATURE_INFO" >&2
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
