#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
mkdir -p build dist
zig_bin=zig
if ! command -v zig >/dev/null; then
    zig_bin=/c/Users/12813/AppData/Local/Programs/Python/Python314/Lib/site-packages/ziglang/zig.exe
fi
echo '1 24 "MiniClock.manifest"' > build/clock.rc
if [[ -f assets/MiniClock.ico ]]; then
    echo '1 ICON "assets/MiniClock.ico"' >> build/clock.rc
fi
export MSYS2_ARG_CONV_EXCL=/fo
if command -v cygpath >/dev/null; then
    export ZIG_GLOBAL_CACHE_DIR="$(cygpath -w "$PWD/build/cache")"
fi
"$zig_bin" rc /fo build/clock.res build/clock.rc
"$zig_bin" cc -target x86_64-windows-gnu -std=c11 -Wall -Wextra -Os -ffunction-sections -fdata-sections -s -Wl,--gc-sections -Wl,--subsystem,windows src/main.c build/clock.res -luser32 -lgdi32 -lshell32 -ladvapi32 -o dist/MiniClock.exe
echo "dist/MiniClock.exe $(wc -c < dist/MiniClock.exe) bytes"
