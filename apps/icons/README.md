# gbOS Toolbox icon

`gbos-toolbox.svg` is the canonical icon: a self-contained SVG container (the
artwork is raster — glow, scanlines and the cream bezel do not vectorize
cleanly, so the 256 px PNG is embedded as base64). It has clean transparency and
no white fringe, so it can be placed on light or dark surfaces.

Source of truth is `branding/`:

- `branding/src/logo-original.webp` — the artwork as delivered.
- `branding/src/logo-master-1024.png` — cut out: alpha derived from the cream
  bezel's circle, white decontaminated at the edge.
- `branding/png/gbos-toolbox-{1024..32}.png` — launcher, dock, desktop, window
  manager and Touch Bar sizes, each rendered at its own resolution.
- `branding/png/ic_launcher_foreground.png` — Android adaptive foreground.
- `branding/palette.json` — accents sampled from the logo.

Regenerate everything from the original image:

```sh
cd branding && python3 from-image.py src/logo-original.webp
```

The Linux host APK contains the same icon (`tools/usb/brand-linuxhost-apk.sh`)
and the Toolbox APK takes its mipmap from `branding/png/gbos-toolbox-256.png`;
both use the local debug key. Never commit that keystore or API keys.
