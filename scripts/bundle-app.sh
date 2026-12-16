#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(sed -n 's/.*public static let version = "\(.*\)".*/\1/p' Sources/ImageCompareCore/AppInfo.swift | head -n 1)"
if [[ -z "$VERSION" ]]; then
    echo "Failed to read version from Sources/ImageCompareCore/AppInfo.swift" >&2
    exit 1
fi

echo "Building ImageCompare $VERSION (release)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/ImageCompare"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "Release binary not found at $BIN_PATH" >&2
    exit 1
fi

APP_DIR="$ROOT_DIR/dist/ImageCompare.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/ImageCompare"
chmod +x "$APP_DIR/Contents/MacOS/ImageCompare"

sed "s/@VERSION@/$VERSION/g" packaging/macos/Info.plist.template > "$APP_DIR/Contents/Info.plist"

ICONSET_TMP="$(mktemp -d)"
trap 'rm -rf "$ICONSET_TMP"' EXIT
ICONSET_DIR="$ICONSET_TMP/AppIcon.iconset"
swift scripts/generate-icon.swift "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP_DIR"

echo "Created bundle at $APP_DIR"
