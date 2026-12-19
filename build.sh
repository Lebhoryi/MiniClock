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
    "$ROOT_DIR/Sources/MCSettings.m"
    "$ROOT_DIR/Sources/MCClockPanel.m"
    "$ROOT_DIR/Sources/MCClockView.m"
    "$ROOT_DIR/Sources/MCAppDelegate.m"
    "$ROOT_DIR/Sources/main.m"
)

echo "Cleaning build directory..."
rm -rf "$BUILD_DIR" "$DMG_PATH"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

SDK_PATH="$(xcrun --show-sdk-path)"
BIN_ARM64="$BUILD_DIR/MiniClock-arm64"
BIN_X86="$BUILD_DIR/MiniClock-x86_64"
OUT_BIN="$MACOS_DIR/MiniClock"

COMMON_FLAGS=(
    -fobjc-arc
    -Os
    -flto
    -Wall -Wextra -Werror
    -isysroot "$SDK_PATH"
    -mmacosx-version-min=13.0
    -framework Cocoa
    -framework CoreText
    -Wl,-dead_strip
)

echo "Compiling arm64 binary with xcrun clang..."
xcrun clang -arch arm64 "${COMMON_FLAGS[@]}" "${SOURCES[@]}" -o "$BIN_ARM64"
xcrun strip -x "$BIN_ARM64"

echo "Attempting x86_64 binary for universal build..."
if xcrun clang -arch x86_64 "${COMMON_FLAGS[@]}" "${SOURCES[@]}" -o "$BIN_X86"; then
    xcrun strip -x "$BIN_X86"
    echo "Creating universal binary..."
    xcrun lipo -create -output "$OUT_BIN" "$BIN_ARM64" "$BIN_X86"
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

echo "Losslessly optimizing icon PNGs..."
python3 - "$ICONSET_DIR" << 'PYEOF'
import os, struct, sys, zlib

def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c

def optimize_png(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        return 0, 0
    pos = 8
    ihdr = None
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos+4])[0]
        ctype = data[pos+4:pos+8]
        chunk = data[pos+8:pos+8+length]
        pos += 12 + length
        if ctype == b"IHDR":
            ihdr = chunk
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break
    if ihdr is None:
        return len(data), len(data)
    w, h, bit_depth, color_type, comp, filt, interlace = struct.unpack(">IIBBBBB", ihdr)
    if bit_depth != 8 or color_type != 6 or interlace != 0:
        return len(data), len(data)

    raw = zlib.decompress(bytes(idat))
    bpp = 4
    stride = w * bpp
    rows = []
    idx = 0
    for y in range(h):
        ftype = raw[idx]
        idx += 1
        row = bytearray(raw[idx:idx+stride])
        idx += stride
        prev = rows[y - 1] if y > 0 else bytes(stride)
        if ftype == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + paeth(a, b, c)) & 0xFF
        rows.append(bytes(row))

    # Re-filter each row with minimum sum-of-abs-diffs heuristic (lossless)
    filtered = bytearray()
    for y in range(h):
        row = rows[y]
        prev = rows[y - 1] if y > 0 else bytes(stride)
        candidates = []
        candidates.append((0, row))
        s1 = bytearray(stride)
        s2 = bytearray(stride)
        s3 = bytearray(stride)
        s4 = bytearray(stride)
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            s1[i] = (row[i] - a) & 0xFF
            s2[i] = (row[i] - b) & 0xFF
            s3[i] = (row[i] - ((a + b) >> 1)) & 0xFF
            s4[i] = (row[i] - paeth(a, b, c)) & 0xFF
        candidates.extend([(1, bytes(s1)), (2, bytes(s2)), (3, bytes(s3)), (4, bytes(s4))])
        best_f, best_b = min(candidates, key=lambda item: sum(x if x < 128 else 256 - x for x in item[1]))
        filtered.append(best_f)
        filtered.extend(best_b)

    compressed = zlib.compress(bytes(filtered), level=9)
    def mkchunk(ctype, payload):
        crc = zlib.crc32(ctype + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + ctype + payload + struct.pack(">I", crc)
    out = b"\x89PNG\r\n\x1a\n" + mkchunk(b"IHDR", ihdr) + mkchunk(b"IDAT", compressed) + mkchunk(b"IEND", b"")
    if len(out) < len(data):
        with open(path, "wb") as f:
            f.write(out)
        return len(data), len(out)
    return len(data), len(data)

iconset = sys.argv[1]
orig_total = 0
new_total = 0
for name in sorted(os.listdir(iconset)):
    if name.endswith(".png"):
        o, n = optimize_png(os.path.join(iconset, name))
        orig_total += o
        new_total += n
print(f"Icon PNGs: {orig_total // 1024}K -> {new_total // 1024}K")
PYEOF

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"

echo "Ad-hoc signing MiniClock.app..."
codesign --force --deep --sign - "$APP_DIR"

echo "Staging DMG contents..."
mkdir -p "$DMG_STAGING"
ditto "$APP_DIR" "$DMG_STAGING/MiniClock.app"
ln -s /Applications "$DMG_STAGING/Applications"

echo "Creating compressed HFS+ DMG..."
hdiutil create \
    -volname "MiniClock" \
    -srcfolder "$DMG_STAGING" \
    -ov \
    -fs HFS+ \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

echo "Cleaning temporary build artifacts..."
rm -rf "$ICONSET_DIR" "$DMG_STAGING"

echo "Done!"
echo "App: $APP_DIR"
echo "DMG: $DMG_PATH"
