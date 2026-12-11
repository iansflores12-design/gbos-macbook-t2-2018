#!/usr/bin/env python3
"""Convierte la imagen del logo (fondo blanco) en un PNG con alfa limpio.

Uso:
    python3 from-image.py ENTRADA.png|webp [--out DIR]

El recorte es "quirúrgico" en el sentido de que no recorta un círculo a mano:
- el exterior se detecta como la región *neutra y clara* conectada al borde
  (el bisel crema tiene croma, así que frena la propagación y se conserva);
- el borde se suaviza con una máscara de 3x3 y se "descontamina" el blanco:
  C = (P - (1-a)*blanco) / a, que es lo que elimina el halo al poner el icono
  sobre fondo oscuro;
- se recorta al contenido con un margen del 2 % y se centra en un lienzo
  cuadrado, para que el disco llene el icono como en el original.

Salidas en DIR (por defecto branding/):
    png/gbos-toolbox-{1024,512,256,128,64,48,32}.png
    png/ic_launcher_foreground.png      (lienzo con margen para el adaptativo)
    gbos-toolbox.svg                    (contenedor con el PNG embebido)
    src/logo-raw.png                    (copia del original, sin tocar)

Requiere numpy; la conversión de formato la hace ffmpeg/sips.
"""
import json
import os
import shutil
import subprocess
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SIZES = [1024, 512, 256, 128, 64, 48, 32]


def load_rgba(path):
    """Devuelve un array HxWx4 uint8 usando ffmpeg (no hay Pillow)."""
    if path.lower().endswith(".webp"):
        tmp = os.path.join("/tmp", "gbos-logo-in.png")
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", path, tmp],
                       check=True)
        path = tmp
    probe = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0",
         "-show_entries", "stream=width,height", "-of", "csv=p=0", path],
        check=True, capture_output=True, text=True).stdout.strip().split(",")
    w, h = int(probe[0]), int(probe[1])
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-f", "rawvideo",
         "-pix_fmt", "rgba", "-"], check=True, capture_output=True).stdout
    arr = np.frombuffer(raw, dtype=np.uint8)
    return arr.reshape((h, w, 4)).copy()


def exterior_mask(rgb):
    """True en el fondo blanco/gris conectado al borde de la imagen."""
    r, g, b = (rgb[:, :, i].astype(np.int16) for i in range(3))
    mx = np.maximum(np.maximum(r, g), b)
    mn = np.minimum(np.minimum(r, g), b)
    neutral = (mx - mn) <= 10
    light = mn >= 140
    cand = neutral & light

    mask = np.zeros_like(cand, dtype=bool)
    mask[0, :] = cand[0, :]
    mask[-1, :] = cand[-1, :]
    mask[:, 0] = cand[:, 0]
    mask[:, -1] = cand[:, -1]

    for _ in range(4000):
        grow = mask.copy()
        grow[1:, :] |= mask[:-1, :]
        grow[:-1, :] |= mask[1:, :]
        grow[:, 1:] |= mask[:, :-1]
        grow[:, :-1] |= mask[:, 1:]
        grow &= cand
        if np.array_equal(grow, mask):
            break
        mask = grow
    return mask


def distance_to_bg(bg, cap=6):
    """Distancia (Chebyshev, en px) de cada píxel al fondo, saturada en cap."""
    d = np.zeros(bg.shape, dtype=np.float32)
    grown = bg.copy()
    for k in range(1, cap + 1):
        nxt = grown.copy()
        nxt[1:, :] |= grown[:-1, :]
        nxt[:-1, :] |= grown[1:, :]
        nxt[:, 1:] |= grown[:, :-1]
        nxt[:, :-1] |= grown[:, 1:]
        ring = nxt & ~grown
        d[ring] = k
        grown = nxt
    # lo que no se alcanzó en `cap` px es interior sólido, no borde
    d[~grown] = cap
    return d


def disc_alpha(rgb):
    """Alfa circular a partir del bisel crema (el arte es un disco).

    El render trae sombra y un borde difuso que, al recortar por color, deja
    un fleco irregular visible sobre fondo oscuro. Como el isotipo es un
    círculo, se mide su centro/radio con los píxeles del bisel y se corta con
    una rampa de 2 px: borde limpio y simétrico, sombra fuera.
    """
    r, g, b = (rgb[:, :, i].astype(np.int16) for i in range(3))
    cream = (r > 195) & (g > 185) & (b > 150) & ((r - b) > 8)
    ys, xs = np.where(cream)
    if len(ys) < 100:
        return None, None
    cy, cx = float(ys.mean()), float(xs.mean())
    dist = np.hypot(xs - cx, ys - cy)
    radius = float(np.percentile(dist, 99.7)) - 1.5

    yy, xx = np.mgrid[0:rgb.shape[0], 0:rgb.shape[1]]
    d = np.hypot(xx - cx, yy - cy)
    a = np.clip((radius - d) / 1.6 + 0.5, 0.0, 1.0)
    return a, {"center": [round(cx, 1), round(cy, 1)], "radius": round(radius, 1)}


def cutout(rgba):
    rgb = rgba[:, :, :3]
    out = rgba.copy()
    bg = exterior_mask(rgb)

    # 1) corte geométrico del disco (elimina sombra y fleco)
    a, info = disc_alpha(rgb)
    if a is None:
        # sin bisel reconocible: se cae al recorte por color
        d = distance_to_bg(bg, cap=6)
        a = np.clip((d - 0.75) / 2.0, 0.0, 1.0)
        a[bg] = 0.0
    else:
        print("from-image: disco", json.dumps(info), file=sys.stderr)
    a[bg & (a < 0.5)] = 0.0
    info = info or {}
    info["alpha"] = a

    # Descontaminación del blanco en el borde.
    aa = a[:, :, None]
    with np.errstate(invalid="ignore", divide="ignore"):
        dec = (rgb.astype(np.float64) - (1.0 - aa) * 255.0) / np.maximum(aa, 1e-6)
    dec = np.clip(dec, 0, 255)
    border = (a > 0) & (a < 1)
    out[:, :, :3] = np.where(border[:, :, None], dec.astype(np.uint8), rgb)
    out[:, :, 3] = (a * 255.0 + 0.5).astype(np.uint8)

    # El exterior puro debe quedar exactamente en alfa 0 (sin flecos).
    out[bg, 3] = 0
    out[out[:, :, 3] < 3, 3] = 0
    return out, info


def crop_square(img, info, margin=0.02):
    alpha = img[:, :, 3]
    ys, xs = np.where(alpha > 8)
    if len(ys) == 0:
        raise SystemExit("from-image: no encuentro el logo (todo transparente)")
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    img = img[y0:y1, x0:x1]
    h, w = img.shape[:2]
    side = int(max(h, w) * (1 + 2 * margin))
    canvas = np.zeros((side, side, 4), dtype=np.uint8)
    oy, ox = (side - h) // 2, (side - w) // 2
    canvas[oy:oy + h, ox:ox + w] = img
    if info and "center" in info:
        info = dict(info)
        info["center"] = [info["center"][0] - x0 + ox, info["center"][1] - y0 + oy]
    return canvas, info


def circle_alpha(shape, center, radius, ramp):
    yy, xx = np.mgrid[0:shape[0], 0:shape[1]]
    d = np.hypot(xx - center[0], yy - center[1])
    return np.clip((radius - d) / ramp + 0.5, 0.0, 1.0)


def render_sizes(master, info, png_dir):
    """Cada tamaño se recorta en su propia resolución: un borde de 1,6 px en
    el original se convertiría en escalones visibles al ampliarlo."""
    native = master.shape[0]
    made = []
    tmp = os.path.join("/tmp", "gbos-logo-master.png")
    write_png(master, tmp)
    for size in SIZES:
        dst = os.path.join(png_dir, f"gbos-toolbox-{size}.png")
        if size == native:
            shutil.copyfile(tmp, dst)
            made.append(dst)
            continue
        scaled = os.path.join("/tmp", f"gbos-logo-{size}.png")
        resize(tmp, size, scaled)
        img = load_rgba(scaled)
        if info and "center" in info:
            scale = size / float(native)
            c = [info["center"][0] * scale, info["center"][1] * scale]
            r = info["radius"] * scale
            ramp = max(1.6, 2.4 * scale)
            a = circle_alpha(img.shape, c, r, ramp)
            # Descontaminar el blanco tb. en esta resolución: si no, queda un
            # filo claro de 1-2 px que sobre fondo oscuro parece un halo.
            yy, xx = np.mgrid[0:img.shape[0], 0:img.shape[1]]
            near = np.abs(np.hypot(xx - c[0], yy - c[1]) - r) <= (ramp + 1.0)
            aa = a[:, :, None]
            with np.errstate(invalid="ignore", divide="ignore"):
                dec = (img[:, :, :3].astype(np.float64) - (1.0 - aa) * 255.0) / np.maximum(aa, 1e-6)
            edge = near & (a > 0.02) & (a < 0.98)
            img[:, :, :3] = np.where(edge[:, :, None],
                                     np.clip(dec, 0, 255).astype(np.uint8),
                                     img[:, :, :3])
            img[:, :, 3] = (a * 255.0 + 0.5).astype(np.uint8)
            bgc = a < 0.004
            img[bgc, 3] = 0
        write_png(img, dst)
        made.append(dst)
    return made


def write_png(arr, path):
    h, w = arr.shape[:2]
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo",
         "-pix_fmt", "rgba", "-s", f"{w}x{h}", "-i", "-", "-frames:v", "1", path],
        input=arr.tobytes(), check=True)


def resize(src, size, dst):
    subprocess.run(["sips", "-z", str(size), str(size), src, "--out", dst],
                   check=True, capture_output=True)


def svg_wrap(png_path, size, dst):
    import base64
    with open(png_path, "rb") as f:
        b64 = base64.b64encode(f.read()).decode("ascii")
    svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" '
        f'viewBox="0 0 {size} {size}">\n'
        '  <title>gbOS Toolbox</title>\n'
        '  <!-- Contenedor: el arte es raster (resplandor y scanlines), embebido\n'
        '       para que el SVG sea autocontenido y no dependa de rutas. -->\n'
        f'  <image width="{size}" height="{size}" '
        f'xlink:href="data:image/png;base64,{b64}" '
        'xmlns:xlink="http://www.w3.org/1999/xlink"/>\n</svg>\n')
    with open(dst, "w", encoding="utf-8") as f:
        f.write(svg)


def preview_check(img):
    """Comprueba el resultado: esquinas, centro opaco y halo en el borde."""
    h, w = img.shape[:2]
    a = img[:, :, 3]
    corners = [int(a[0, 0]), int(a[0, -1]), int(a[-1, 0]), int(a[-1, -1])]
    center = int(a[h // 2, w // 2])
    # píxeles semitransparentes con color casi blanco = halo
    semi = (a > 8) & (a < 245)
    rgb = img[:, :, :3].astype(np.int16)
    whitish = (rgb.min(axis=2) > 235) & semi
    return {
        "size": [w, h],
        "corners_alpha": corners,
        "center_alpha": center,
        "semi_px": int(semi.sum()),
        "white_halo_px": int(whitish.sum()),
    }


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    src = sys.argv[1]
    out = HERE
    if "--out" in sys.argv:
        out = sys.argv[sys.argv.index("--out") + 1]

    rgba = load_rgba(src)
    if rgba.shape[2] == 4 and rgba[:, :, 3].min() < 250:
        print("from-image: la entrada ya tiene transparencia; recortando igualmente")
    cut, info = cutout(rgba)
    master, info = crop_square(cut, info)

    png_dir = os.path.join(out, "png")
    src_dir = os.path.join(out, "src")
    os.makedirs(png_dir, exist_ok=True)
    os.makedirs(src_dir, exist_ok=True)

    master_path = os.path.join(src_dir, "logo-master-1024.png")
    write_png(master, master_path)
    if not src.lower().endswith(".png"):
        shutil.copyfile(src, os.path.join(src_dir, "logo-original" + os.path.splitext(src)[1]))

    render_sizes(master, info, png_dir)

    # Icono adaptativo: el disco ocupa el 66 % del lienzo (zona segura de 72 dp).
    fg = np.zeros((1024, 1024, 4), dtype=np.uint8)
    inner = 680
    tmp_small = os.path.join("/tmp", "gbos-logo-fg.png")
    resize(master_path, inner, tmp_small)
    fg_img = load_rgba(tmp_small)
    oy, ox = (1024 - inner) // 2, (1024 - inner) // 2
    fg[oy:oy + inner, ox:ox + inner] = fg_img
    write_png(fg, os.path.join(png_dir, "ic_launcher_foreground.png"))

    # 256 px embebido: suficiente para cualquier tamaño de icono y el SVG
    # queda en ~100 KB en vez de ~700 KB.
    svg_wrap(os.path.join(png_dir, "gbos-toolbox-256.png"), 256,
             os.path.join(out, "gbos-toolbox.svg"))

    # Paleta derivada del arte (acentos), sin tocar los tokens de la UI.
    opaque = master[master[:, :, 3] > 200][:, :3].astype(np.int16)
    palette = {}
    for name, mask in {
        "green": (opaque[:, 1] > opaque[:, 0] + 30) & (opaque[:, 1] > opaque[:, 2] + 20),
        "cream": (opaque[:, 0] > 210) & (opaque[:, 1] > 200) & (opaque[:, 2] < opaque[:, 1] - 8),
        "amber": (opaque[:, 0] > 200) & (opaque[:, 1] > 140) & (opaque[:, 1] < 220) & (opaque[:, 2] < 120),
        "ink": (opaque.max(axis=1) < 60),
    }.items():
        if mask.any():
            med = np.median(opaque[mask], axis=0).astype(int)
            palette[name] = "#%02X%02X%02X" % tuple(med)
    with open(os.path.join(out, "palette.json"), "w", encoding="utf-8") as f:
        json.dump({"source": "branding/src/logo-master-1024.png",
                   "colors": palette,
                   "sizes": SIZES}, f, indent=2)
        f.write("\n")

    print(json.dumps(preview_check(master), indent=2))
    print("from-image: escrito", out)


if __name__ == "__main__":
    main()
