#!/usr/bin/env bash
set -euo pipefail

# This machine's xcode-select points at Command Line Tools and the Xcode licence
# has not been accepted. SwiftPM can still use the installed Xcode toolchain if
# the SDK and XCTest search paths are supplied explicitly. Once the user accepts
# the Xcode licence, plain `swift test` should work in a normal Xcode setup.

XCODE_DEVELOPER="${XCODE_DEVELOPER:-/Applications/Xcode.app/Contents/Developer}"
MACOS_SDK="$XCODE_DEVELOPER/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
XCTEST_USR_LIB="$XCODE_DEVELOPER/Platforms/MacOSX.platform/Developer/usr/lib"
XCTEST_FRAMEWORKS="$XCODE_DEVELOPER/Platforms/MacOSX.platform/Developer/Library/Frameworks"
XCTEST_PRIVATE_FRAMEWORKS="$XCODE_DEVELOPER/Platforms/MacOSX.platform/Developer/Library/PrivateFrameworks"

export DEVELOPER_DIR="$XCODE_DEVELOPER"
export SDKROOT="$MACOS_SDK"
export PATH="$XCODE_DEVELOPER/Toolchains/XcodeDefault.xctoolchain/usr/bin:$PATH"
export DYLD_FRAMEWORK_PATH="$XCTEST_FRAMEWORKS:$XCTEST_PRIVATE_FRAMEWORKS${DYLD_FRAMEWORK_PATH:+:$DYLD_FRAMEWORK_PATH}"
export DYLD_LIBRARY_PATH="$XCTEST_USR_LIB${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"

swift test \
  --sdk "$MACOS_SDK" \
  -Xswiftc -I -Xswiftc "$XCTEST_USR_LIB" \
  -Xswiftc -F -Xswiftc "$XCTEST_FRAMEWORKS" \
  -Xswiftc -F -Xswiftc "$XCTEST_PRIVATE_FRAMEWORKS" \
  -Xswiftc -L -Xswiftc "$XCTEST_USR_LIB" \
  --disable-xctest \
  "$@"
