# Install and verify

Everything below is reproducible from this repository; nothing depends on the
machine the work was done on except the Android SDK for building the APKs.

## 1. Payload

`install.sh` copies these directories into `/postinstall/gbos` on the installed
system (they are in `DIRS` and in the quick-update list):

```
firmware patched audio installer kmod modules surface ksu touchbar tools security
toolbox power drivers branding linux
```

New in this work: `toolbox/`, `power/`, `drivers/`, `branding/` and
`linux/integration.sh` + `linux/bridge.sh`. `gbos.cfg` gains
`TOUCHBAR_DRM_ISOLATE`, `TOOLBOX` and `ADAPTIVE_CHARGING` (all default `1`).

## 2. APKs

Both hosts build with the Android SDK (build-tools + platform; JDK 17):

```sh
cd touchbar/host && ./build.sh     # -> apps/gbos-touchbar.apk
cd toolbox/host  && ./build.sh     # -> apps/gbos-toolbox.apk
```

`ANDROID_SDK` overrides `~/Library/Android/sdk`. `build.sh` compiles the Java,
dexes it, links resources, aligns and signs with a **local** debug keystore that
is generated on first use and never committed. The APKs are packaged with the
image; `.gitignore` keeps `*.apk` and keystores out of git.

Install on a running system:

```sh
adb install -r apps/gbos-touchbar.apk
adb install -r apps/gbos-toolbox.apk
```

## 3. Services (hook.sh)

At `boot_completed`, after `gbos_powerd`/`gbos_doctor`/`gbos_linuxd`:

| Service | Gate | What it does |
|---|---|---|
| `gbos_tbisolate` | `TOUCHBAR_DRM_ISOLATE=1` | verifies the OLED is on its own card, snapshots and guards `wm size`/`wm density` |
| `gbos_toolboxd` | `TOOLBOX=1` | root backend: drains the app queue, writes `state.json` |
| `gbos_tbwatchdog` | `TOUCHBAR_DRM_ISOLATE=1` | reconnects the bar after suspend/lid/daemon restart |
| `gbos_bridge` | `LINUX=1` | read-only: logs which Android folders the Linux container sees |
| `gbos_charge` | `ADAPTIVE_CHARGING=1` | applies the battery-health policy, rechecks every 5 min |

The bar itself still starts the way it did (`start gbos_touchbar` after the
8 s settle). Logs: `/data/local/tmp/gbos-touchbar-isolation.log`,
`gbos-touchbar-watchdog.log`, `gbos-toolbox/toolboxd.log`, `gbos-bridge.log`,
`gbos-charge.log`.

## 4. Linux runtime

`linux/integration.sh` is the single source for the mount/env contract. Mounts
inside the rootfs namespace:

```
proc  -> /proc      sysfs -> /sys      devtmpfs/devpts -> /dev
tmpfs -> /run       tmpfs -> /tmp      /dev/shm (shared memory)
socket dirs: /run/user/<uid>/{pulse,pipewire-0,bus}, $XDG_RUNTIME_DIR
```

Exported environment (`integration.sh env`):

```
DISPLAY=:0            (X apps, via the host Xwayland)
WAYLAND_DISPLAY=wayland-0
XDG_RUNTIME_DIR=/run/user/1000
PULSE_SERVER=unix:/run/user/1000/pulse/native
DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
GDK_SCALE / QT_SCALE_FACTOR / GDK_DPI_SCALE  (per Retina scale)
ELECTRON_OZONE_PLATFORM_HINT=auto  SDL_VIDEODRIVER=wayland
```

DPI per toolkit is applied by `integration.sh dpi <scale>` (GTK, Qt5/6, SDL2,
Electron, X11/Xresources) so apps are not blurry or oversized on the 15" Retina
panel. The shared folders are Download, Documents, Pictures, Music, Movies and
Videos, mounted by `linuxd` into `/home/user` (see `linux/bridge.sh check`).

## 5. Biometrics

```sh
sh security/faceid.py selftest                     # descriptor sanity, no camera
sh security/face.sh enroll                         # captures from the T2 camera
sh security/face.sh verify                         # >= 2 frames, same result
sh security/fingerprint.sh status                  # Touch ID via T2 SEP
```

Thresholds live in `security/faceid.py` (`THRESHOLD=0.85`, `MARGIN=0.05`) and are
calibrated by `selftest` (same-person min vs different-person max; the observed
separation is printed). Templates are `0600` under the user's config dir; PIN is
always the fallback. The enrollment UI in Toolbox (Módulo 4 → *Biometría*)
drives the same scripts.

## 6. Verification checklist

```sh
sh -n hook.sh install.sh toolbox/bin/gbos-toolboxd touchbar/*.sh \
      drivers/*.sh power/*.sh linux/*.sh security/*.sh update/components.sh
python3 -m py_compile security/faceid.py tools/gemini/gemini.py
python3 security/faceid.py selftest | jq -e .ok
sh drivers/audit.sh --root /tmp/fakesys --json             # synthetic sysfs
GBOS_STATE=/tmp/tbtest sh toolbox/bin/gbos-toolboxd --once && \
  jq -e . /tmp/tbtest/gbos-toolbox/state.json
node toolbox/mcp/server.js <<'EOF'
{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"validate_tokens","arguments":{}}}
EOF
cd toolbox/host && ./build.sh && cd ../../touchbar/host && ./build.sh
```

Regression tests for the Touch Bar services and the shared folder, and for the native Toolbox (commands vs. the daemon, state paths, encoding):

```sh
sh tools/test/touchbar-bridge.sh
sh tools/test/toolbox-native.sh
```

Per-boot logs: `logs/boot-N/{touchbar-isolation,touchbar-watchdog,bridge}.txt`.

## 7. Independent updates

`update/components.sh` updates `android` and `linux` separately and keeps both
readable to each other:

```sh
sh update/components.sh status
sh update/components.sh apply android      # does not touch the rootfs
sh update/components.sh apply linux        # does not touch the system image
sh update/components.sh rollback <comp>
```

Each component keeps its own version file and payload; user data, Toolbox
settings, keys, icons and biometric templates live outside both payloads and
survive either update. The shared folders live in Android's user storage, outside both payloads, and
`linuxd` mounts them again each time the container starts.
