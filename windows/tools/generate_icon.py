#!/usr/bin/env python3
"""Generate MiniClock Windows icon assets.

Ports the macOS icon identity from Scripts/generate_icon.swift:
dark rounded-square squircle with a subtle vertical gradient, two matte-black
flip-clock tiles and bold white "10" / "09" digits.  Sizes below 32 px use
minimal white bars per tile so the motif stays legible at 16x16.

Outputs:
  windows/assets/MiniClock.ico       (16,24,32,48,64,128,256; BMP<=48, PNG>=64)
  windows/assets/icon_preview.png    (256x256 RGBA preview)

Requires Pillow (PIL) for rasterisation; ICO container encoding is done with
the standard library only.  Deterministic: same input -> same bytes.
Run from anywhere: paths resolve relative to this script.
"""
from __future__ import annotations

import io
import struct
import zlib
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SIZES = [16, 24, 32, 48, 64, 128, 256]
BMP_SIZES_MAX = 48  # 32-bit BMP DIB for small frames, PNG for larger ones

WINDOWS_DIR = Path(__file__).resolve().parent.parent
ASSETS_DIR = WINDOWS_DIR / "assets"
ICO_PATH = ASSETS_DIR / "MiniClock.ico"
PREVIEW_PATH = ASSETS_DIR / "icon_preview.png"


def _supersample(size: int) -> int:
    # Render at >= 256px (up to 512px) then downscale with Lanczos.
    return max(4, min(16, (512 + size - 1) // size))


def _font(size_px: int):
    """Bold monospaced-ish digit font; falls back to Pillow's bundled font."""
    candidates = []
    windir = Path("C:/Windows/Fonts")
    candidates += [
        windir / "consolab.ttf",
        windir / "segoeuib.ttf",
        windir / "arialbd.ttf",
        Path("/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"),
        Path("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"),
        Path("/System/Library/Fonts/SFNSMono.ttf"),
    ]
    for path in candidates:
        try:
            if path.exists():
                return ImageFont.truetype(str(path), size_px)
        except Exception:
            pass
    try:
        return ImageFont.load_default(size=size_px)
    except Exception:
        return ImageFont.load_default()


def _rounded_mask(size_px: int, rect, radius: float) -> Image.Image:
    mask = Image.new("L", (size_px, size_px), 0)
    d = ImageDraw.Draw(mask)
    x0, y0, x1, y1 = rect
    d.rounded_rectangle([x0, y0, x1, y1], radius=radius, fill=255)
    return mask


def _composite_rounded(base: Image.Image, color, rect, radius, scale: int):
    """Composite a solid rounded rect (with straight alpha) onto base."""
    w, h = base.size
    x0, y0, x1, y1 = rect
    r, g, b, a = color
    layer = Image.new("RGBA", (w, h), (r, g, b, 0))
    mask = _rounded_mask(w, rect, radius)
    if a < 255:
        mask = mask.point(lambda v: int(v * a / 255))
    layer.putalpha(mask)
    base.alpha_composite(layer)


def _shadow(base: Image.Image, rect, radius, color, offset, blur, scale: int):
    x0, y0, x1, y1 = rect
    ox, oy = offset
    r, g, b, a = color
    layer = Image.new("RGBA", base.size, (r, g, b, 0))
    mask = Image.new("L", base.size, 0)
    d = ImageDraw.Draw(mask)
    d.rounded_rectangle([x0 + ox, y0 + oy, x1 + ox, y1 + oy], radius=radius, fill=a)
    if blur > 0:
        mask = mask.filter(ImageFilter.GaussianBlur(radius=blur))
    layer.putalpha(mask)
    base.alpha_composite(layer)


def render_icon(size: int) -> Image.Image:
    """Render the MiniClock icon at `size` px as RGBA."""
    S = _supersample(size)
    P = size * S  # working canvas (final pixels * S)

    def px(v: float) -> float:
        return v * S

    canvas = Image.new("RGBA", (P, P), (0, 0, 0, 0))

    # --- Background squircle (ported from Swift: inset 9.5%, radius 22.5%) ---
    inset = size * 0.095
    bg_x0, bg_y0 = inset, inset
    bg_x1, bg_y1 = size - inset, size - inset
    bg_w = bg_x1 - bg_x0
    bg_radius = bg_w * 0.225
    bg_rect = (px(bg_x0), px(bg_y0), px(bg_x1), px(bg_y1))

    # Drop shadow (Swift: offset -2% down, blur 4%, black 35%)
    _shadow(
        canvas,
        bg_rect,
        px(bg_radius),
        (0, 0, 0, int(255 * 0.35)),
        (0, px(size * 0.02)),
        px(size * 0.04),
        S,
    )

    # Vertical gradient 0.22,0.23,0.26 (top) -> 0.10,0.10,0.12 (bottom)
    grad = Image.new("RGBA", (P, P), (0, 0, 0, 255))
    top = (56, 59, 66)
    bot = (26, 26, 31)
    rows = []
    for yy in range(P):
        t = yy / max(1, P - 1)
        rows.append(
            (
                round(top[0] + (bot[0] - top[0]) * t),
                round(top[1] + (bot[1] - top[1]) * t),
                round(top[2] + (bot[2] - top[2]) * t),
                255,
            )
        )
    row_img = Image.new("RGBA", (1, P))
    row_img.putdata(rows)
    grad = row_img.resize((P, P), Image.Resampling.BILINEAR)

    bg_mask = _rounded_mask(P, bg_rect, px(bg_radius))
    canvas.alpha_composite(Image.composite(grad, Image.new("RGBA", (P, P), (0, 0, 0, 0)), bg_mask))

    # Subtle outer border white alpha 0.14 (Swift: inset 0.4%, width 0.8%)
    border_inset = px(max(0.5, size * 0.004))
    border_w = max(1, round(px(max(1.0, size * 0.008))))
    border_mask = Image.new("L", (P, P), 0)
    bd = ImageDraw.Draw(border_mask)
    bx0, by0, bx1, by1 = (bg_rect[0] + border_inset, bg_rect[1] + border_inset,
                          bg_rect[2] - border_inset, bg_rect[3] - border_inset)
    bd.rounded_rectangle(
        [bx0, by0, bx1, by1],
        radius=max(0, px(bg_radius) - border_inset),
        outline=int(255 * 0.14 * 0.9),
        width=border_w,
    )
    border_layer = Image.new("RGBA", (P, P), (255, 255, 255, 0))
    border_layer.putalpha(border_mask)
    canvas.alpha_composite(border_layer)

    # --- Two matte-black flip-clock tiles (Swift: pad 10%, gap 6%, h 56%) ---
    inner_pad = bg_w * 0.10
    gap = bg_w * 0.06
    tile_w = (bg_w - inner_pad * 2 - gap) / 2.0
    tile_h = (bg_y1 - bg_y0) * 0.56
    tile_y = (bg_y0 + bg_y1) / 2.0 - tile_h / 2.0
    tile_radius = tile_w * 0.20

    labels = ["10", "09"]
    font_size = tile_h * 0.50
    font = _font(max(1, round(px(font_size))))
    # Pillow's bundled Aileron is regular weight; add stroke to match bold.
    use_stroke = True
    try:
        if font.getname()[0].lower() == "consolas":
            use_stroke = False
    except Exception:
        pass

    # Scale-invariant final-pixel details
    tile_shadow_off = size * 0.012
    tile_shadow_blur = size * 0.025
    tile_border_w = max(1, round(px(max(0.5, size * 0.005))))
    seam_h = max(1, round(px(max(1.0, size * 0.006))))

    for index, label in enumerate(labels):
        tx0 = bg_x0 + inner_pad + index * (tile_w + gap)
        ty0 = tile_y
        tx1 = tx0 + tile_w
        ty1 = ty0 + tile_h
        trect = (px(tx0), px(ty0), px(tx1), px(ty1))
        tr = px(tile_radius)

        # Tile cast shadow (Swift: black 45%, offset 1.2% down, blur 2.5%)
        _shadow(
            canvas,
            trect,
            tr,
            (0, 0, 0, int(255 * 0.45)),
            (0, px(tile_shadow_off)),
            px(tile_shadow_blur),
            S,
        )

        # Base tile: #0a0a0a (0.04,0.04,0.04)
        _composite_rounded(canvas, (10, 10, 10, 255), trect, tr, S)

        # Flip-clock two-tone: upper half #161616 (0.085), clipped to tile
        tile_mask = _rounded_mask(P, trect, tr)
        upper_mask = Image.new("L", (P, P), 0)
        ImageDraw.Draw(upper_mask).rectangle(
            [trect[0], trect[1], trect[2], (trect[1] + trect[3]) / 2.0], fill=255
        )
        two_tone_mask = Image.composite(upper_mask, Image.new("L", (P, P), 0), tile_mask)
        two_tone = Image.new("RGBA", (P, P), (22, 22, 22, 0))
        two_tone.putalpha(two_tone_mask)
        canvas.alpha_composite(two_tone)

        # Subtle centre seam (dark line + faint lower highlight)
        mid_y = (ty0 + ty1) / 2.0
        seam = Image.new("RGBA", (P, P), (0, 0, 0, 0))
        sd = ImageDraw.Draw(seam)
        inset_x = max(px(1.0), px(tile_w * 0.03))
        sd.rectangle(
            [trect[0] + inset_x, px(mid_y) - seam_h / 2.0,
             trect[2] - inset_x, px(mid_y) + seam_h / 2.0],
            fill=(0, 0, 0, 200),
        )
        hair_h = max(1, round(S * 0.6))
        sd.rectangle(
            [trect[0] + inset_x, px(mid_y) + seam_h / 2.0,
             trect[2] - inset_x, px(mid_y) + seam_h / 2.0 + hair_h],
            fill=(255, 255, 255, 18),
        )
        seam.putalpha(Image.composite(seam.getchannel("A"), Image.new("L", (P, P), 0), tile_mask))
        canvas.alpha_composite(seam)

        # Tile border white alpha 0.16
        tm2 = Image.new("L", (P, P), 0)
        td = ImageDraw.Draw(tm2)
        inset_b = tile_border_w / 2.0
        td.rounded_rectangle(
            [trect[0] + inset_b, trect[1] + inset_b, trect[2] - inset_b, trect[3] - inset_b],
            radius=max(0, tr - inset_b),
            outline=int(255 * 0.16),
            width=tile_border_w,
        )
        bl = Image.new("RGBA", (P, P), (255, 255, 255, 0))
        bl.putalpha(tm2)
        canvas.alpha_composite(bl)

        draw = ImageDraw.Draw(canvas)
        if size >= 32:
            stroke_w = max(1, round(px(font_size * 0.035))) if use_stroke else 0
            bbox = draw.textbbox((0, 0), label, font=font, stroke_width=stroke_w)
            tw = bbox[2] - bbox[0]
            th = bbox[3] - bbox[1]
            cx = (trect[0] + trect[2]) / 2.0
            cy = (trect[1] + trect[3]) / 2.0
            draw.text(
                (cx - tw / 2.0 - bbox[0], cy - th / 2.0 - bbox[1]),
                label,
                font=font,
                fill=(255, 255, 255, 255),
                stroke_width=stroke_w,
                stroke_fill=(255, 255, 255, 255),
            )
        else:
            # 16/24 px: crisp minimal white bar keeps the tile motif legible.
            bar_w = tile_w * 0.56
            bar_h = max(1.0, tile_h * 0.22)
            bcx, bcy = (tx0 + tx1) / 2.0, (ty0 + ty1) / 2.0
            bar_rect = (
                px(bcx - bar_w / 2.0), px(bcy - bar_h / 2.0),
                px(bcx + bar_w / 2.0), px(bcy + bar_h / 2.0),
            )
            _composite_rounded(canvas, (255, 255, 255, int(255 * 0.92)), bar_rect, px(bar_h * 0.35), S)

    # Downsample working canvas to final size
    final = canvas.resize((size, size), Image.Resampling.LANCZOS)
    return final


def encode_png(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, format="PNG", optimize=False)
    return buf.getvalue()


def encode_bmp_dib(img: Image.Image) -> bytes:
    """32-bit BGRA bottom-up DIB with 1-bit AND mask, as embedded in .ico."""
    rgba = img.convert("RGBA")
    w, h = rgba.size
    pixels = rgba.load()
    xor_rows = bytearray()
    for y in range(h - 1, -1, -1):
        row = bytearray()
        for x in range(w):
            r, g, b, a = pixels[x, y]
            row += bytes((b, g, r, a))
        xor_rows += row
    and_stride = ((w + 31) // 32) * 4
    and_mask = bytes(and_stride * h)  # all zero: use alpha channel
    header = struct.pack(
        "<IiiHHIIiiII",
        40,          # biSize
        w,           # biWidth
        h * 2,       # biHeight (XOR + AND)
        1,           # biPlanes
        32,          # biBitCount
        0,           # biCompression = BI_RGB
        len(xor_rows) + len(and_mask),  # biSizeImage
        0, 0,        # pixels per meter
        0, 0,        # colors used/important
    )
    return header + bytes(xor_rows) + and_mask


def write_ico(path: Path, frames):
    """frames: list of (size, payload_bytes, is_png)."""
    count = len(frames)
    header = struct.pack("<HHH", 0, 1, count)
    directory = bytearray()
    data = bytearray()
    offset = 6 + 16 * count
    for size, payload, is_png in frames:
        w_byte = 0 if size >= 256 else size
        h_byte = 0 if size >= 256 else size
        directory += struct.pack(
            "<BBBBHHII",
            w_byte, h_byte, 0, 0,
            1,       # color planes
            32,      # bits per pixel
            len(payload),
            offset,
        )
        data += payload
        offset += len(payload)
    path.write_bytes(header + bytes(directory) + bytes(data))


def main() -> int:
    ASSETS_DIR.mkdir(parents=True, exist_ok=True)

    frames = []
    preview = None
    for size in SIZES:
        img = render_icon(size)
        if size == 256:
            preview = img
        if size <= BMP_SIZES_MAX:
            frames.append((size, encode_bmp_dib(img), False))
        else:
            frames.append((size, encode_png(img), True))

    write_ico(ICO_PATH, frames)
    assert preview is not None
    preview.save(PREVIEW_PATH, format="PNG", optimize=False)

    print(f"Wrote {ICO_PATH} ({ICO_PATH.stat().st_size} bytes)")
    print(f"Wrote {PREVIEW_PATH} ({PREVIEW_PATH.stat().st_size} bytes)")
    for size, payload, is_png in frames:
        kind = "PNG" if is_png else "BMP"
        print(f"  {size:>3}x{size:<3} {kind} {len(payload):>6} bytes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
