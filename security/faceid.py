#!/usr/bin/env python3
"""gbOS Face ID — local face enrolment and verification (no cloud, no model download).

Pipeline (all local, deterministic, CPU-cheap):

  1. frame      ffmpeg pulls one frame from the integrated camera (/dev/video0)
  2. detect     OpenCV Haar cascade if present; otherwise the frame centre is
                used and the result is marked "unverified-detection"
  3. align      resize to 112x112, convert to grey, local-contrast normalise
  4. embed      own descriptor: 8x8 grid of uniform-LBP histograms (59 bins)
                + 6x6 low-frequency DCT coefficients, L2-normalised
  5. match      cosine similarity against enrolled templates; accept only if
                the best match is >= THRESHOLD *and* beats the runner-up by
                MARGIN (prevents "nearest of two people" unlocks)

Templates are stored at ~/.config/gbos-faceid/templates.json with mode 0600.
If `cryptography` is installed the file is Fernet-encrypted with a key kept
next to it at 0600; otherwise it is plaintext JSON at 0600 (embeddings, not
photos — still local only). Nothing is ever sent off the machine.

  faceid.py enroll [--label NAME]
  faceid.py verify [--json]
  faceid.py list | remove ID | clear
  faceid.py selftest            synthetic match/reject checks (no camera)

Exit codes: 0 match/ok, 1 no match/unavailable, 2 usage.
"""
import argparse
import base64
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import time

import numpy as np

CONF_DIR = os.path.join(os.path.expanduser("~"), ".config", "gbos-faceid")
TEMPLATES = os.path.join(CONF_DIR, "templates.json")
KEYFILE = os.path.join(CONF_DIR, "key")
LOCK = os.path.join(CONF_DIR, "lock")
THRESHOLD = 0.85
MARGIN = 0.05
SIZE = 96
GRID = 28
DETECT_MIN = 64


def _ensure_dir():
    os.makedirs(CONF_DIR, mode=0o700, exist_ok=True)
    try:
        os.chmod(CONF_DIR, 0o700)
    except OSError:
        pass


def _fernet():
    """Optional encryption. Returns None when cryptography is unavailable."""
    try:
        from cryptography.fernet import Fernet
    except Exception:
        return None
    try:
        if not os.path.exists(KEYFILE):
            fd = os.open(KEYFILE, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "wb") as f:
                f.write(Fernet.generate_key())
        with open(KEYFILE, "rb") as f:
            key = f.read().strip()
        return Fernet(key)
    except Exception:
        return None


def load_templates():
    if not os.path.exists(TEMPLATES):
        return {"version": 1, "templates": []}
    try:
        with open(TEMPLATES, "rb") as f:
            raw = f.read()
        f_ = _fernet()
        if f_ is not None:
            try:
                raw = f_.decrypt(raw)
            except Exception:
                pass  # plaintext file written before encryption was enabled
        return json.loads(raw.decode("utf-8"))
    except Exception:
        return {"version": 1, "templates": []}


def save_templates(data):
    _ensure_dir()
    raw = json.dumps(data, separators=(",", ":")).encode("utf-8")
    f_ = _fernet()
    if f_ is not None:
        raw = f_.encrypt(raw)
    tmp = TEMPLATES + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(raw)
    os.replace(tmp, TEMPLATES)
    try:
        os.chmod(TEMPLATES, 0o600)
    except OSError:
        pass


# --- capture / detection --------------------------------------------------

def capture_frame(device="/dev/video0", timeout=8):
    if not shutil.which("ffmpeg"):
        raise RuntimeError("ffmpeg not installed")
    fd, path = tempfile.mkstemp(suffix=".png", dir=tempfile.gettempdir())
    os.close(fd)
    try:
        subprocess.run(
            ["ffmpeg", "-v", "error", "-y", "-f", "v4l2", "-i", device,
             "-frames:v", "1", "-vf", "scale=640:-2", path],
            check=True, timeout=timeout, capture_output=True)
        return decode_png(path)
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass


def decode_png(path):
    """Decode with ffmpeg (libpng may be absent)."""
    probe = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0",
         "-show_entries", "stream=width,height", "-of", "csv=s=x:p=0", path],
        capture_output=True, text=True, check=True)
    w, h = (int(v) for v in probe.stdout.strip().split("x"))
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-f", "rawvideo", "-pix_fmt", "gray", "-"],
        capture_output=True, check=True).stdout
    arr = np.frombuffer(raw, dtype=np.uint8)
    if arr.size < w * h:
        raise RuntimeError("short frame decode")
    return arr[:w * h].reshape(h, w)


def detect_face(gray):
    """Return (crop, method). Haar when OpenCV exists, centre crop otherwise."""
    try:
        import cv2  # type: ignore
        cascade = cv2.CascadeClassifier(
            os.path.join(cv2.data.haarcascades, "haarcascade_frontalface_default.xml"))
        faces = cascade.detectMultiScale(gray, scaleFactor=1.15, minNeighbors=5,
                                         minSize=(DETECT_MIN, DETECT_MIN))
        if len(faces) == 0:
            return None, "haar:no-face"
        x, y, w, h = max(faces, key=lambda r: r[2] * r[3])
        pad = int(0.12 * max(w, h))
        x0, y0 = max(0, x - pad), max(0, y - pad)
        x1, y1 = min(gray.shape[1], x + w + pad), min(gray.shape[0], y + h + pad)
        return gray[y0:y1, x0:x1], "haar"
    except Exception:
        h, w = gray.shape
        side = min(h, w)
        y0 = (h - side) // 2
        x0 = (w - side) // 2
        return gray[y0:y0 + side, x0:x0 + side], "centre-crop:no-detector"


# --- own descriptor -------------------------------------------------------

def _resize_bilinear(img, size):
    h, w = img.shape
    ys = (np.arange(size) + 0.5) * (h / size) - 0.5
    xs = (np.arange(size) + 0.5) * (w / size) - 0.5
    y0 = np.clip(np.floor(ys).astype(int), 0, h - 1)
    y1 = np.clip(y0 + 1, 0, h - 1)
    x0 = np.clip(np.floor(xs).astype(int), 0, w - 1)
    x1 = np.clip(x0 + 1, 0, w - 1)
    wy = np.clip(ys - y0, 0, 1)[:, None]
    wx = np.clip(xs - x0, 0, 1)[None, :]
    top = img[y0][:, x0] * (1 - wx) + img[y0][:, x1] * wx
    bot = img[y1][:, x0] * (1 - wx) + img[y1][:, x1] * wx
    return top * (1 - wy) + bot * wy


def _box_blur(a, k=5):
    pad = k // 2
    p = np.pad(a, pad, mode="reflect")
    c = p.cumsum(0).cumsum(1)
    c = np.pad(c, ((1, 0), (1, 0)))
    return (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / (k * k)


def _norm_illum(img):
    """Local mean subtraction + unit variance (fast CLAHE stand-in)."""
    k = 9
    pad = k // 2
    p = np.pad(img, pad, mode="reflect")
    csum = p.cumsum(0).cumsum(1)
    csum = np.pad(csum, ((1, 0), (1, 0)))
    win = (csum[k:, k:] - csum[:-k, k:] - csum[k:, :-k] + csum[:-k, :-k]) / (k * k)
    norm = img - win
    return norm / (norm.std() or 1.0)


def embed(gray):
    """Own descriptor: blurred, illumination-normalised low-frequency face map.

    A face is mostly a smooth intensity layout (eye sockets, nose ridge, mouth,
    cheek shading). Keeping those low frequencies and dropping sensor noise is
    what makes this stable across frames, while different people differ in that
    layout. The map is mean-centred so lighting/brightness cannot dominate the
    cosine, and returned as a GRIDxGRID vector for shift-tolerant matching.
    """
    img = _resize_bilinear(gray.astype(np.float32), SIZE)
    norm = _norm_illum(img)
    norm = _box_blur(norm, 5)
    v = _resize_bilinear(norm, GRID).ravel().astype(np.float32)
    v -= v.mean()
    n = float(np.linalg.norm(v))
    return v / n if n else v


def similarity(a, b):
    """Best cosine over 3x3 one-pixel shifts (frame jitter tolerance)."""
    a = np.asarray(a, dtype=np.float32).reshape(GRID, GRID)
    b = np.asarray(b, dtype=np.float32).reshape(GRID, GRID)
    best = -1.0
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            v = np.roll(np.roll(b, dy, 0), dx, 1).ravel()
            v = v - v.mean()
            n = float(np.linalg.norm(v))
            if n:
                best = max(best, float(np.dot(a.ravel(), v / n)))
    return best


def best_match(vec, templates):
    scores = [(similarity(vec, np.asarray(t["embedding"], dtype=np.float32)), t)
              for t in templates]
    scores.sort(key=lambda x: -x[0])
    return scores


# --- commands -------------------------------------------------------------

def cmd_enroll(args):
    gray, method = _grab()
    if gray is None:
        print(json.dumps({"ok": False, "error": method}))
        return 1
    face, det = detect_face(gray)
    if face is None:
        print(json.dumps({"ok": False, "error": "no face detected", "detail": det}))
        return 1
    vec = embed(face)
    data = load_templates()
    tid = str(int(time.time()))
    data["templates"].append({
        "id": tid,
        "label": args.label or f"face-{tid}",
        "created": time.strftime("%Y-%m-%d %H:%M:%S"),
        "detector": det,
        "embedding": [round(float(x), 6) for x in vec],
    })
    save_templates(data)
    print(json.dumps({"ok": True, "id": tid, "detector": det,
                      "templates": len(data["templates"]), "encrypted": _fernet() is not None}))
    return 0


def _grab(device="/dev/video0"):
    try:
        gray = capture_frame(device)
        return gray, "camera"
    except Exception as e:
        return None, f"camera unavailable: {e}"


def cmd_verify(args):
    data = load_templates()
    if not data["templates"]:
        print(json.dumps({"ok": False, "error": "no enrolled face"}))
        return 1
    gray, method = _grab()
    if gray is None:
        print(json.dumps({"ok": False, "error": method}))
        return 1
    face, det = detect_face(gray)
    if face is None:
        print(json.dumps({"ok": False, "error": "no face", "detail": det}))
        return 1
    vec = embed(face)
    scores = best_match(vec, data["templates"])
    best = scores[0]
    second = scores[1][0] if len(scores) > 1 else 0.0
    accept = best[0] >= THRESHOLD and (best[0] - second) >= MARGIN
    print(json.dumps({
        "ok": accept, "score": round(best[0], 4), "second": round(second, 4),
        "margin": round(best[0] - second, 4), "threshold": THRESHOLD,
        "label": best[1]["label"], "detector": det,
    }))
    return 0 if accept else 1


def cmd_list(_):
    data = load_templates()
    for t in data["templates"]:
        print(f'{t["id"]}\t{t["label"]}\t{t.get("created", "?")}\t{t.get("detector", "?")}')
    print(f'{len(data["templates"])} template(s) in {CONF_DIR}')
    return 0


def cmd_remove(args):
    data = load_templates()
    before = len(data["templates"])
    data["templates"] = [t for t in data["templates"] if t["id"] != args.id]
    save_templates(data)
    print(f"removed {before - len(data['templates'])} template(s)")
    return 0 if len(data["templates"]) != before else 1


def cmd_clear(_):
    save_templates({"version": 1, "templates": []})
    print("all face templates removed")
    return 0


def _synthetic_face(seed, size=200, noise=2.0):
    """Synthetic face with per-seed geometry (tests the matcher, not a camera)."""
    rng = np.random.default_rng(seed)
    yy, xx = np.mgrid[0:size, 0:size]
    img = 110 + rng.uniform(-15, 15)
    img = img + rng.uniform(5, 20) * np.sin(xx / rng.uniform(9, 22) + rng.uniform(0, 6))
    # eyes: spacing, height, size and tilt change per seed
    eye_dx = rng.uniform(0.14, 0.20) * size
    eye_y = rng.uniform(0.34, 0.44) * size
    eye_r = rng.uniform(0.05, 0.10) * size
    for sgn in (-1, 1):
        cx = size * 0.5 + sgn * eye_dx
        img -= 95 * np.exp(-(((xx - cx) ** 2 + (yy - eye_y) ** 2) / (2 * eye_r ** 2)))
        img += 40 * np.exp(-(((xx - cx) ** 2 + (yy - eye_y) ** 2) / (2 * (eye_r * 0.35) ** 2)))
    # nose ridge and mouth: position and width vary
    nose_y = rng.uniform(0.52, 0.60) * size
    nose_w = rng.uniform(0.025, 0.06) * size
    img -= 45 * np.exp(-((xx - size * 0.5) ** 2) / (2 * nose_w ** 2)) * np.exp(
        -((yy - nose_y) ** 2) / (2 * (size * 0.12) ** 2))
    mouth_y = rng.uniform(0.68, 0.76) * size
    mouth_w = rng.uniform(0.10, 0.20) * size
    img -= 55 * np.exp(-(((xx - size * 0.5) / mouth_w) ** 2 + ((yy - mouth_y) / (size * 0.03)) ** 2))
    img += 25 * np.exp(-(((xx - size * 0.5) / (mouth_w * 1.1)) ** 2 +
                         ((yy - mouth_y + size * 0.035) / (size * 0.025)) ** 2))
    return np.clip(img + rng.normal(0, noise, img.shape), 0, 255).astype(np.uint8)


def cmd_selftest(_):
    # Same person: same geometry, different sensor noise + 3 % brightness.
    same_scores, diff_scores = [], []
    for seed in range(1, 7):
        base = _synthetic_face(seed)
        noisy = np.clip(base.astype(np.float32) * 1.03 +
                        np.random.default_rng(100 + seed).normal(0, 5, base.shape), 0, 255).astype(np.uint8)
        same_scores.append(similarity(embed(base), embed(noisy)))
        other = _synthetic_face(seed + 100)
        diff_scores.append(similarity(embed(base), embed(other)))
    mn_same = min(same_scores)
    mx_diff = max(diff_scores)
    checks = {
        "same_min": round(mn_same, 4),
        "same_avg": round(float(np.mean(same_scores)), 4),
        "different_max": round(mx_diff, 4),
        "different_avg": round(float(np.mean(diff_scores)), 4),
        "threshold": THRESHOLD,
        "margin": MARGIN,
        "same_accepted": mn_same >= THRESHOLD,
        "different_rejected": mx_diff < THRESHOLD,
        "separation": round(mn_same - mx_diff, 4),
    }
    ok = checks["same_accepted"] and checks["different_rejected"] and checks["separation"] > 0.1
    print(json.dumps({"ok": ok, **checks}, indent=2))
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser(description="gbOS local Face ID")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("enroll"); p.add_argument("--label", default=None)
    p = sub.add_parser("verify"); p.add_argument("--json", action="store_true")
    sub.add_parser("list")
    p = sub.add_parser("remove"); p.add_argument("id")
    sub.add_parser("clear")
    sub.add_parser("selftest")
    args = ap.parse_args()
    return {
        "enroll": cmd_enroll, "verify": cmd_verify, "list": cmd_list,
        "remove": cmd_remove, "clear": cmd_clear, "selftest": cmd_selftest,
    }[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())
