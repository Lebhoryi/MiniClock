#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/MiniClock.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
DMG_STAGING="$BUILD_DIR/dmg-staging"
DMG_PATH="$ROOT_DIR/MiniClock.dmg"

SOURCES=(
    "$ROOT_DIR/Sources/Settings.swift"
    "$ROOT_DIR/Sources/ClockView.swift"
    "$ROOT_DIR/Sources/ClockPanel.swift"
    "$ROOT_DIR/Sources/AppDelegate.swift"
    "$ROOT_DIR/Sources/main.swift"
)

echo "Cleaning build directory..."
rm -rf "$BUILD_DIR" "$DMG_PATH"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

SDK_PATH="$(xcrun --show-sdk-path)"
BIN_ARM64="$BUILD_DIR/MiniClock-arm64"
BIN_X86="$BUILD_DIR/MiniClock-x86_64"
OUT_BIN="$MACOS_DIR/MiniClock"

echo "Compiling arm64 binary..."
swiftc -O -whole-module-optimization \
    -target arm64-apple-macosx13.0 \
    -sdk "$SDK_PATH" \
    -Xlinker -dead_strip \
    -framework Cocoa \
    -framework CoreText \
    "${SOURCES[@]}" \
    -o "$BIN_ARM64"
strip -x "$BIN_ARM64"

echo "Attempting x86_64 binary for universal build..."
if swiftc -O -whole-module-optimization \
    -target x86_64-apple-macosx13.0 \
    -sdk "$SDK_PATH" \
    -Xlinker -dead_strip \
    -framework Cocoa \
    -framework CoreText \
    "${SOURCES[@]}" \
    -o "$BIN_X86"; then
    strip -x "$BIN_X86"
    echo "Creating universal binary..."
    lipo -create -output "$OUT_BIN" "$BIN_ARM64" "$BIN_X86"
else
    echo "x86_64 slice unavailable; using arm64 binary."
    cp "$BIN_ARM64" "$OUT_BIN"
fi
rm -f "$BIN_ARM64" "$BIN_X86"
chmod +x "$OUT_BIN"

echo "Copying Info.plist..."
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "Generating app icon..."
swift "$ROOT_DIR/Scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"

echo "Ad-hoc signing MiniClock.app..."
codesign --force --deep --sign - "$APP_DIR"

echo "Staging DMG contents..."
mkdir -p "$DMG_STAGING"
ditto "$APP_DIR" "$DMG_STAGING/MiniClock.app"
ln -s /Applications "$DMG_STAGING/Applications"

echo "Creating compressed DMG..."
hdiutil create \
    -volname "MiniClock" \
    -srcfolder "$DMG_STAGING" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

echo "Cleaning temporary build artifacts..."
rm -rf "$ICONSET_DIR" "$DMG_STAGING"

echo "Done!"
echo "App: $APP_DIR"
echo "DMG: $DMG_PATH"
