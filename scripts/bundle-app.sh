#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

UNIVERSAL=false
PACKAGE=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --universal)
            UNIVERSAL=true
            shift
            ;;
        --package)
            PACKAGE=true
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--universal] [--package]" >&2
            exit 1
            ;;
    esac
done

VERSION="$(sed -n 's/.*public static let version = "\(.*\)".*/\1/p' Sources/ImageCompareCore/AppInfo.swift | head -n 1)"
if [[ -z "$VERSION" ]]; then
    echo "Failed to read version from Sources/ImageCompareCore/AppInfo.swift" >&2
    exit 1
fi

APP_DIR="$ROOT_DIR/dist/ImageCompare.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

if [[ "$UNIVERSAL" == true ]]; then
    echo "Building ImageCompare $VERSION (universal release: arm64 + x86_64)..."
    swift build -c release --arch arm64
    swift build -c release --arch x86_64

    ARM64_BIN="$(swift build -c release --arch arm64 --show-bin-path)/ImageCompare"
    X86_BIN="$(swift build -c release --arch x86_64 --show-bin-path)/ImageCompare"
    if [[ ! -x "$ARM64_BIN" || ! -x "$X86_BIN" ]]; then
        echo "Universal release binaries missing ($ARM64_BIN, $X86_BIN)" >&2
        exit 1
    fi

    lipo -create "$ARM64_BIN" "$X86_BIN" -output "$APP_DIR/Contents/MacOS/ImageCompare"
    LIPO_INFO="$(lipo -info "$APP_DIR/Contents/MacOS/ImageCompare")"
    echo "$LIPO_INFO"
    grep -q "arm64" <<<"$LIPO_INFO"
    grep -q "x86_64" <<<"$LIPO_INFO"
else
    echo "Building ImageCompare $VERSION (release)..."
    swift build -c release

    BIN_DIR="$(swift build -c release --show-bin-path)"
    BIN_PATH="$BIN_DIR/ImageCompare"
    if [[ ! -x "$BIN_PATH" ]]; then
        echo "Release binary not found at $BIN_PATH" >&2
        exit 1
    fi

    cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/ImageCompare"
fi

chmod +x "$APP_DIR/Contents/MacOS/ImageCompare"

sed "s/@VERSION@/$VERSION/g" packaging/macos/Info.plist.template > "$APP_DIR/Contents/Info.plist"

WORK_TMP="$(mktemp -d)"
trap 'rm -rf "$WORK_TMP"' EXIT

ICONSET_DIR="$WORK_TMP/AppIcon.iconset"
swift scripts/generate-icon.swift "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP_DIR"

echo "Created bundle at $APP_DIR"

if [[ "$PACKAGE" == true ]]; then
    if [[ "$UNIVERSAL" == true ]]; then
        ARCH_TAG="universal"
    else
        ARCH_TAG="$(uname -m)"
    fi

    ZIP_NAME="ImageCompare-${VERSION}-macos-${ARCH_TAG}.zip"
    DMG_NAME="ImageCompare-${VERSION}-macos-${ARCH_TAG}.dmg"
    ZIP_PATH="$ROOT_DIR/dist/$ZIP_NAME"
    DMG_PATH="$ROOT_DIR/dist/$DMG_NAME"

    rm -f "$ZIP_PATH" "$DMG_PATH" "$ROOT_DIR/dist/SHA256SUMS.txt"

    echo "Packaging $ZIP_NAME..."
    ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

    echo "Packaging $DMG_NAME..."
    DMG_STAGE="$WORK_TMP/dmg"
    mkdir -p "$DMG_STAGE"
    ditto "$APP_DIR" "$DMG_STAGE/ImageCompare.app"
    ln -s /Applications "$DMG_STAGE/Applications"
    hdiutil create -volname "Image Compare ${VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"

    (cd "$ROOT_DIR/dist" && shasum -a 256 "$ZIP_NAME" "$DMG_NAME" > SHA256SUMS.txt)
    echo "Packaged release artifacts in $ROOT_DIR/dist"
fi
