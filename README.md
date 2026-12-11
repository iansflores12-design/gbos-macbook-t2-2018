# gbOS MacBook Pro 2018

Replicable overlay for gbOS86 on MacBookPro15,1 (T2): Touch Bar host, Gemini API client, stability, audio, HID and installer tooling.

## Security

- Never commit Gemini API keys.
- Configure keys inside Linux Toolbox at `$HOME/.config/gbos-gemini/config.json` with `gbos-gemini-set-key`.
- The CLI reads local keys/models there; no key is embedded in the Android APK or repository.

## Gemini

The `gemini.py` client supports multiple API keys and models. Models are tried in order, then each fallback key.

```sh
gbos-gemini "Explain this in Spanish"
```

### Gemini in the Touch Bar (cloud, not Nano)

The sparkle key on the right opens a panel with a free prompt and the usual on-device actions (summarize, proofread, rewrite, translate, explain). It calls the cloud API with the key stored in Linux Toolbox; it does **not** use the signed Gemini Nano/AICore service, which has no working HAL on this T2 port.

1. Inside Linux Toolbox run `gbos-gemini-set-key` (the key is read without echo).
2. Tap the sparkle on the Touch Bar. `tb-exec.sh` runs `gbos-gemini` inside the container and the panel shows the answer.
3. `Copiar` puts the answer on the clipboard; `Cerrar` dismisses the panel.

The key stays in `$HOME/.config/gbos-gemini/config.json` inside the Linux home. It is not embedded in the APK, the repository or Android's data partition, and the panel refuses to open while the keyguard is locked. If Linux Toolbox is not running, the panel says so instead of pretending.

## Touch Bar and Linux Toolbox visual assets

- The Touch Bar overlay uses the embedded Google Sans Flex font and screen/keyboard backlight sliders.
- `apps/icons/gbos-toolbox.svg` is the canonical vector icon; `tools/usb/brand-linuxhost-apk.sh` embeds it in a locally rebuilt host APK and signs with the local debug key.
- The Linux rootfs overlay installs Google Sans Flex, a Fontconfig sans-serif preference, the scalable SVG icon, and `gbos-app-icon` for copying an installed app's `Icon=` entry to another `.desktop` launcher.
- Screen and keyboard backlight controls are sliders.
- The keyboard slider only writes a real `/sys/class/leds/*kbd*` or `/sys/class/backlight/*kbd*` device.
- Touch ID enrollment/unlock goes through `security/fingerprint.sh` (T2 SEP via `t2_sep_transport`) and reports `hardware:false` honestly when the SEP is not reachable; PIN remains the fallback. Face unlock (`security/faceid.py`) is a local camera descriptor with no liveness detection — see `docs/LIMITATIONS.md`.
- Gemini in the Touch Bar uses the cloud key from Linux Toolbox: see **Gemini in the Touch Bar** above. The signed Nano/AICore service is not used.

## Toolbox, Touch Bar isolation, biometrics and updates

- `toolbox/host/src` is the native Toolbox (Android views, Material 3 from the system's dynamic colours, no WebView); `toolbox/host/build.sh` builds `apps/gbos-toolbox.apk`. `toolbox/app` is the old HTML version, kept as a browser demo. All privileged work is done by the root daemon `toolbox/bin/gbos-toolboxd`, which only executes a validated command queue and writes `state.json` (0644) — see `docs/TOOLBOX.md`.
- The OLED stays off the main compositor: `touchbar/panel.conf` (2170×60) + `touchbar/isolation.sh` + `touchbar/watchdog.sh`, started by `gbos_tbisolate`/`gbos_tbwatchdog` when `TOUCHBAR_DRM_ISOLATE=1`.
- Drivers (audio/camera/input/audit) live in `drivers/`; the audit excludes Wi-Fi and its baseline report is `docs/DRIVERS-AUDIT.md`.
- Linux apps: `linux/integration.sh` (mounts, env, DPI per toolkit), `linux/bridge.sh` (reports the folders `linuxd` shares with Android), `tools/linux/gbos-icon` / `gbos-app-pin` (icon import + desktop/dock/Launchpad pinning), `update/components.sh` (independent Android/Linux updates with rollback).
- Biometrics: `security/fingerprint.sh` (Touch ID), `security/faceid.py` + `face.sh` (camera), `security/lockscreen.sh`, `security/suspend.sh`, `security/backlight.sh`.
- Module 5 (Apps): `toolbox/app/js/modules/apps.js` + `tools/apps/gbos-apk-icon`; installs APKs, extracts an installed app's icon into a persistent vault (`/data/gbos-icons`), generates tinted variants and uninstalls while keeping the icon — Linux apps and their icons are untouched.
- Install, environment and verification steps: `docs/INSTALL.md`. Design/MCP workflow: `docs/MCP.md`. Known gaps: `docs/LIMITATIONS.md`.

## Build

```sh
cd touchbar/host && ./build.sh     # apps/gbos-touchbar.apk
cd toolbox/host  && ./build.sh     # apps/gbos-toolbox.apk
```

Install or remove Linux apps from Toolbox:

```sh
gbos-app-manager install /path/to/app.AppImage
gbos-app-manager install /path/to/package.deb
gbos-app-manager list
gbos-app-manager uninstall my-app
```

The AppImage is copied to `~/Applications`, gets a native `.desktop` launcher and is executable. `.deb` packages use `apt` inside the Toolbox container.

Copy a launcher icon after installing the new app:

```sh
gbos-app-icon org.gnome.Terminal ~/.local/share/applications/my-new-app.desktop
```

The target `.desktop` file must exist; the tool preserves its `Exec=` and other metadata and only replaces `Icon=`. Its user-level override is placed where the Linux app manager scans desktop entries.

## USB payload

```sh
./tools/usb/build-usb.sh /Volumes/GBOSSYS/gbos "$HOME/Desktop/GBOS-INSTALLER-USB"
```

This stages a clean reproducible payload. Format the final removable disk and copy `gbos/` to its root in macOS; do not touch `disk0s4` manually.
