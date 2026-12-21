#!/usr/bin/env python3
"""Parse and verify windows/assets/MiniClock.ico (stdlib only)."""
from __future__ import annotations

import struct
import sys
from pathlib import Path

ICO_PATH = Path(__file__).resolve().parent.parent / "assets" / "MiniClock.ico"


def check_png(payload: bytes) -> tuple[int, int]:
    if payload[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("bad PNG signature")
    w, h = struct.unpack(">II", payload[16:24])
    return w, h


def check_bmp(payload: bytes) -> tuple[int, int, int]:
    (bi_size, bi_w, bi_h, bi_planes, bi_bpp) = struct.unpack("<IiiHH", payload[:16])
    if bi_size != 40 or bi_planes != 1:
        raise ValueError("unexpected BMP header")
    h = abs(bi_h) // 2
    return bi_w, h, bi_bpp


def main() -> int:
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else ICO_PATH
    if not path.exists():
        print(f"ERROR: {path} not found")
        return 1
    raw = path.read_bytes()
    reserved, ico_type, count = struct.unpack("<HHH", raw[:6])
    print(f"File: {path}")
    print(f"Size: {len(raw)} bytes ({len(raw) / 1024:.1f} KB)")
    print(f"ICO header: reserved={reserved} type={ico_type} count={count}")
    if reserved != 0 or ico_type != 1:
        print("ERROR: not a valid ICO header")
        return 1

    required = {16, 24, 32, 48, 64, 128, 256}
    found = set()
    ok = True
    print(f"{'#':>2}  {'dirWxH':>9}  {'realWxH':>9}  {'bpp':>4}  {'format':>6}  {'bytes':>7}  {'offset':>7}")
    for i in range(count):
        entry = raw[6 + i * 16: 6 + (i + 1) * 16]
        w, h, colors, res, planes, bpp, size, offset = struct.unpack("<BBBBHHII", entry)
        dw = w or 256
        dh = h or 256
        payload = raw[offset: offset + size]
        if len(payload) != size:
            print(f"{i}: ERROR truncated payload")
            ok = False
            continue
        fmt = "PNG" if payload[:8] == b"\x89PNG\r\n\x1a\n" else "BMP"
        try:
            if fmt == "PNG":
                rw, rh = check_png(payload)
                rbpp = 32 if bpp == 0 else bpp
            else:
                rw, rh, rbpp = check_bmp(payload)
        except Exception as exc:
            print(f"{i}: ERROR {exc}")
            ok = False
            continue
        if (dw, dh) != (rw, rh) or dw != dh or bpp != 32 or rbpp != 32:
            ok = False
        found.add(dw)
        print(f"{i:>2}  {dw:>4}x{dh:<4}  {rw:>4}x{rh:<4}  {bpp:>4}  {fmt:>6}  {size:>7}  {offset:>7}")

    missing = sorted(required - found)
    if missing:
        print(f"ERROR: missing sizes: {missing}")
        ok = False
    if ok and count == len(required):
        print("OK: all 7 required frames present, dimensions match, 32-bit payloads, valid containers")
        return 0
    print("FAIL")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
