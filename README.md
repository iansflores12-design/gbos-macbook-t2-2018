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
- Touch ID is not yet connected to a T2 SEP/HAL event; no unlock action is exposed as functional.
- Gemini in the Touch Bar uses the cloud key from Linux Toolbox: see **Gemini in the Touch Bar** above. The signed Nano/AICore service is not used.

## Build

```sh
cd gbos/touchbar/host
./build.sh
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
