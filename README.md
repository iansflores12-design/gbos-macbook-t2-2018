# gbOS MacBook Pro 2018

Replicable overlay for gbOS86 on MacBookPro15,1 (T2): Touch Bar host, Gemini API client, stability, audio, HID and installer tooling.

## Security

- Never commit Gemini API keys.
- Configure keys only in Linux Toolbox:
  - `/data/gbos-linux/.gemini/config.json`
  - run `tools/gemini/set-key.sh`
- API keys and fallback models are read locally by `tools/gemini/gemini.py`.

## Gemini

The `gemini.py` client supports multiple API keys and models. Models are tried in order, then each fallback key.

```sh
python3 tools/gemini/gemini.py "Explain this in Spanish"
```

## Touch Bar

- Screen and keyboard backlight controls are sliders.
- The keyboard slider only writes a real `/sys/class/leds/*kbd*` or `/sys/class/backlight/*kbd*` device.
- Touch ID unlock UI is presented only when SEP/T2 support reports it as available.
- Gemini uses a native bridge without a separate launcher app.

## Build

```sh
cd gbos/touchbar/host
./build.sh
```

## USB payload

```sh
./tools/usb/build-usb.sh /Volumes/GBOSSYS/gbos "$HOME/Desktop/GBOS-INSTALLER-USB"
```

This stages a clean reproducible payload. Format the final removable disk and copy `gbos/` to its root in macOS; do not touch `disk0s4` manually.
