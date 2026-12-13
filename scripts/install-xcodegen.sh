#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="2.49.0"
ARCHIVE_SHA256="ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53"
INSTALL_ROOT="${XCODEGEN_INSTALL_DIR:-$ROOT/build/xcodegen-$VERSION}"
BINARY="$INSTALL_ROOT/xcodegen/bin/xcodegen"
ARCHIVE_URL="https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"

if [[ -x "$BINARY" ]]; then
    printf '%s\n' "$BINARY"
    exit 0
fi

for command_name in curl shasum ditto; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "error: required command not found: $command_name" >&2
        exit 1
    fi
done

mkdir -p "$INSTALL_ROOT"
TMP_ARCHIVE="$(mktemp "${TMPDIR:-/tmp}/xcodegen-$VERSION.XXXXXX.zip")"
trap 'rm -f "$TMP_ARCHIVE"' EXIT

printf 'downloading XcodeGen %s\n' "$VERSION" >&2
curl --fail --location --silent --show-error "$ARCHIVE_URL" -o "$TMP_ARCHIVE"
printf '%s  %s\n' "$ARCHIVE_SHA256" "$TMP_ARCHIVE" | shasum -a256 -c - >/dev/null

rm -rf "$INSTALL_ROOT/xcodegen"
ditto -x -k "$TMP_ARCHIVE" "$INSTALL_ROOT"
if [[ ! -x "$BINARY" ]]; then
    echo "error: pinned XcodeGen binary is missing after extraction: $BINARY" >&2
    exit 1
fi
printf '%s\n' "$BINARY"
