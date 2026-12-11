#!/usr/bin/env python3
"""gbOS Toolbox emblem: surgical cut-out of the circular isotipo.

The source artwork (src/logo-raw.jpg) is a circular badge on a white field.
This script removes *everything* outside the badge so the result is a clean
alpha-channel PNG:

  * finds the badge by scanning for the first non-white pixel ring
    (the cream bezel is B~193, so a 245 threshold catches it and the glow),
  * fits the circle from the outermost non-white pixels (robust to the
    antenna glow, which is inside the bezel),
  * erodes the cut by EDGE_ERODE px so the JPEG's cream->white blend ring is
    *outside* the alpha, instead of leaving a white halo,
  * anti-aliases the rim with 4x4 supersampling (coverage alpha),
  * decontaminates the rim colour: partially transparent pixels take their
    RGB from 3 px further inside, never from the white page,
  * exports 1024/512/256/128/64/48/32 PNGs + an SVG container that embeds
    the 512 px PNG and advertises the badge geometry.

Pure standard library (zlib + subprocess/ffmpeg for decode/scale). No PIL.
Run from gbos/branding:  python3 make-logo.py
"""
import base64
import json
import math
import os
import shutil
import struct
import subprocess
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "src", "logo-raw.jpg")
PNG_DIR = os.path.join(HERE, "png")
SIZES = (1024, 512, 256, 128, 64, 48, 32)
EDGE_ERODE = 1.6      # px cut inside the detected rim (kills the JPEG blend ring)
FEATHER = 1.8         # px of alpha ramp
SUPERSAMPLE = 4       # 4x4 coverage samples per output pixel


def decode_rgb(path):
    """Return (width, height, bytearray RGB) using ffmpeg."""
    if not shutil.which("ffmpeg"):
        sys.exit("make-logo: ffmpeg is required to decode the source")
    probe = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0",
         "-show_entries", "stream=width,height", "-of", "csv=s=x:p=0", path],
        capture_output=True, text=True, check=True)
    w, h = (int(v) for v in probe.stdout.strip().split("x"))
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-f", "rawvideo",
         "-pix_fmt", "rgb24", "-"],
        capture_output=True, check=True).stdout
    if len(raw) != w * h * 3:
        sys.exit("make-logo: unexpected decode size")
    return w, h, bytearray(raw)


def find_circle(w, h, rgb, threshold=245):
    """Centre from the non-white bounding box; radius from the farthest pixel."""
    xs, ys = [], []
    for y in range(h):
        row = y * w * 3
        for x in range(w):
            i = row + x * 3
            if rgb[i] < threshold or rgb[i + 1] < threshold or rgb[i + 2] < threshold:
                xs.append(x)
                ys.append(y)
    if not xs:
        sys.exit("make-logo: source is completely white")
    x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
    cx = (x0 + x1) / 2.0
    cy = (y0 + y1) / 2.0
    # radius: the 99.5th percentile of radial distance, so a stray JPEG speck
    # near the margin cannot inflate the circle.
    radii = sorted(math.hypot(x - cx, y - cy) for x, y in zip(xs, ys))
    r = radii[min(len(radii) - 1, int(len(radii) * 0.995))]
    return cx, cy, r, (x0, y0, x1, y1)


def mask_and_decontaminate(w, h, rgb, cx, cy, r):
    r_cut = max(1.0, r - EDGE_ERODE)
    rgba = bytearray(w * h * 4)
    inv = 1.0 / SUPERSAMPLE
    sub_offsets = [((sx + 0.5) * inv - 0.5, (sy + 0.5) * inv - 0.5)
                   for sy in range(SUPERSAMPLE) for sx in range(SUPERSAMPLE)]
    for y in range(h):
        for x in range(w):
            inside = 0
            for ox, oy in sub_offsets:
                dx = x + ox - cx
                dy = y + oy - cy
                if dx * dx + dy * dy <= r_cut * r_cut:
                    inside += 1
            a = int(round(255.0 * inside / (SUPERSAMPLE * SUPERSAMPLE)))
            o = (y * w + x) * 4
            if a == 0:
                rgba[o:o + 4] = b"\x00\x00\x00\x00"
                continue
            sx_, sy_ = x, y
            if a < 255:
                # pull the colour 3 px toward the centre: never sample white
                dx, dy = cx - x, cy - y
                d = math.hypot(dx, dy) or 1.0
                sx_ = int(round(x + dx / d * 3))
                sy_ = int(round(y + dy / d * 3))
                sx_ = min(w - 1, max(0, sx_))
                sy_ = min(h - 1, max(0, sy_))
            si = (sy_ * w + sx_) * 3
            rgba[o] = rgb[si]
            rgba[o + 1] = rgb[si + 1]
            rgba[o + 2] = rgb[si + 2]
            rgba[o + 3] = a
    return rgba


def write_png(path, w, h, rgba):
    def chunk(tag, data):
        body = tag + data
        return (struct.pack(">I", len(data)) + body +
                struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF))

    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)  # filter: none
        raw += rgba[y * stride:(y + 1) * stride]
    png = (b"\x89PNG\r\n\x1a\n" +
           chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) +
           chunk(b"IDAT", zlib.compress(bytes(raw), 9)) +
           chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(png)


def scale(src, dst, size):
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src,
                    "-vf", f"scale={size}:{size}:flags=lanczos",
                    "-pix_fmt", "rgba", dst], check=True)


def dominant_colours(rgba, w, h, count=6):
    """Coarse quantised palette of opaque pixels (16-level buckets)."""
    buckets = {}
    for i in range(0, len(rgba), 4):
        if rgba[i + 3] < 200:
            continue
        key = (rgba[i] >> 4, rgba[i + 1] >> 4, rgba[i + 2] >> 4)
        b = buckets.setdefault(key, [0, 0, 0, 0])
        b[0] += rgba[i]
        b[1] += rgba[i + 1]
        b[2] += rgba[i + 2]
        b[3] += 1
    ranked = sorted(buckets.values(), key=lambda b: -b[3])[:count]
    out = []
    for r_, g_, b_, n in ranked:
        out.append({"hex": "#%02X%02X%02X" % (r_ // n, g_ // n, b_ // n),
                    "share": round(n / (w * h), 4)})
    return out


def main():
    if not os.path.isfile(SRC):
        sys.exit(f"make-logo: missing {SRC}")
    os.makedirs(PNG_DIR, exist_ok=True)
    w, h, rgb = decode_rgb(SRC)
    cx, cy, r, box = find_circle(w, h, rgb)
    print(f"circle: centre=({cx:.1f},{cy:.1f}) r={r:.1f}px bbox={box}")

    rgba = mask_and_decontaminate(w, h, rgb, cx, cy, r)
    master = os.path.join(PNG_DIR, "gbos-toolbox-1024.png")
    write_png(master, w, h, rgba)

    for size in SIZES:
        dst = os.path.join(PNG_DIR, f"gbos-toolbox-{size}.png")
        if size == w:
            continue
        scale(master, dst, size)
    # Android adaptive-icon foreground/background layers (108dp canvas, 66dp
    # safe zone): the badge at 66% of the canvas.
    fg = os.path.join(PNG_DIR, "ic_launcher_foreground.png")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", master,
                    "-vf", "scale=216:216:flags=lanczos,pad=324:324:(ow-iw)/2:(oh-ih)/2:color=0x00000000",
                    "-pix_fmt", "rgba", fg], check=True)

    with open(master, "rb") as f:
        b64 = base64.b64encode(f.read()).decode("ascii")
    svg = f"""<?xml version="1.0" encoding="UTF-8"?>
<!-- gbOS Toolbox isotipo. Generated by branding/make-logo.py from src/logo-raw.jpg.
     Circle geometry: centre 512,512 r={r:.1f} at 1024px. Alpha is baked in. -->
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024" role="img" aria-label="gbOS Toolbox">
  <title>gbOS Toolbox</title>
  <image x="0" y="0" width="1024" height="1024" href="data:image/png;base64,{b64}"/>
</svg>
"""
    with open(os.path.join(HERE, "gbos-toolbox.svg"), "w", encoding="utf-8") as f:
        f.write(svg)

    palette = dominant_colours(rgba, w, h)
    with open(os.path.join(HERE, "palette.json"), "w", encoding="utf-8") as f:
        json.dump({"source": "src/logo-raw.jpg",
                   "circle": {"cx": round(cx, 1), "cy": round(cy, 1), "r": round(r, 1)},
                   "colours": palette}, f, indent=2)
    print("palette:", ", ".join(c["hex"] for c in palette))
    print(f"wrote {len(SIZES)} sizes + SVG + palette.json to {HERE}")


if __name__ == "__main__":
    main()
