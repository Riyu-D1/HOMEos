#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

if [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

echo '== macOS compile and local Ring push protocol spike =='
swift build
swift test
./.build/debug/ring-push-probe

echo '== iOS arm64 compile/link probe =='
if SDK=$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null); then
    swift build --triple arm64-apple-ios --sdk "$SDK" --build-path .build-ios-compile
    BINARY=.build-ios-compile/arm64-apple-ios/debug/ring-push-probe
    xcrun otool -l "$BINARY" | grep -A5 -E 'LC_BUILD_VERSION|LC_VERSION_MIN_IPHONEOS' | head -20
    echo "iOS compile/link probe binary: $BINARY"
else
    echo 'iPhoneOS SDK unavailable; skipped iOS compile/link probe'
fi
