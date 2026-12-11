# Driver audit — MacBookPro15,1 (A1990, T2)

Scope: **every driver except Wi-Fi.** Network devices (PCI class `0x0280`) and the
`brcmfmac`/`iwlwifi`/`ath*`/`rtw*`/`mt76*` modules are skipped on purpose and
reported as *excluded*; they are not diagnosed and no patch in this tree touches
them.

The authoritative report for a running machine is generated on the device:

```sh
sh drivers/audit.sh                 # Markdown to stdout
sh drivers/audit.sh --out /tmp/drivers.md
sh drivers/audit.sh --json          # {ok, missing, pci:[…], usb:[…], excluded}
```

It is read-only (never loads, unloads or writes a module) and exits `1` when a
*required* component has no bound driver. `--root DIR` audits a mounted image or
a synthetic sysfs, which is how the script is tested in CI:

```sh
sh drivers/audit.sh --root /tmp/fakesys --json
# {"apple_bce":false,"sep":false,"audio":false,"camera":false,
#  "igpu":true,"dgpu":false,"wifi":"excluded"}
```

This page is the baseline for the hardware, what fails and why, and which file
carries each fix.

## Components

| Component | Path | Required | Status / cause when broken | Fix in this tree |
|---|---|---|---|---|
| T2 bridge (`apple-bce`) | `106b:1801` | yes | Not built or not loaded → no audio, camera, Touch Bar, SSD DMA. On T2 Macs the driver must be built with the BCE DMA buffers and loaded **before** the child drivers. | `drivers/modprobe.d/gbos-t2.conf` (softdep order), `drivers/udev/70-gbos-t2.rules`, `drivers/audio-t2.sh`, `drivers/camera-t2.sh` |
| T2 SEP | `106b:1802` | no | Needed only for Touch ID SEP mailboxes; `t2_sep_transport` must be present. Without it `security/fingerprint.sh` reports `hardware:false` and PIN stays the only unlock. | `security/fingerprint.sh` (detects and reports honestly) |
| T2 iBridge NVMe | `106b:1803` | yes | Storage path; a missing driver looks like a random I/O hang, not a disk error. | audit flags it; no runtime patch needed |
| Intel UHD 630 | `8086:3e9b` | yes | `i915`/`xe` not bound → no display at all. | `power/gpu-select.sh` only changes the *preference*, never unbinds the primary |
| Intel HDA | `8086:a170` | yes | Speakers/jack stay silent: codec is CS42L83 behind the T2, so the HDA controller alone is not enough. | `drivers/audio-t2.sh` (route + profile check) |
| AMD Polaris dGPU | `1002:67ef/67ff/67df` | no | `amdgpu` bound while idle drains the battery; unbinding it in the wrong order hangs the compositor. | `power/gpu-select.sh` (power-gated, refuses to touch the active renderer) |
| Camera (T2, UVC over `apple-bce`) | USB `05ac:8514` | yes | boot-23: `uvcvideo` binds `FaceTime HD Camera (Built-in)` and creates the media node. Kernel side works; **not verified** that Android's camera provider or the Linux container gets frames. `facetimehd` is not used on T2. | none verified |
| Keyboard/trackpad | `apple-ibridge` HID | yes | `apple-ib` SPI HID missing → no input, or a stuck button after suspend. | `touchbar/input.conf`, `drivers/input-freeze.sh` |
| Touch Bar OLED | `05ac:8302` | yes | boot-23: only `hid-appletb-kbd` + `hid-appletb-bl` bind. `appletbdrm` is **not in the module set**, so there is no DRM connector: the strip stays in firmware key mode and nothing can draw on it. | needs `appletbdrm` built for this kernel (see `LIMITATIONS.md`) |
| Touch Bar digitizer | HID over iBridge | yes | Touches land on the main display or steal keyboard focus. | `touchbar/tbgrab.c` (EVIOCGRAB + identity calibration) |
| Sensors (ALS, IMU) | `apple-ibridge` HID | no | Auto-brightness and rotation missing. | audited; no patch (reported as optional) |
| Audio jack detect | CS42L83 | no | Headphones plugged in but output stays on speakers. | `drivers/audio-t2.sh --check` verifies the jack switch and the PipeWire profile |
| Broadcom BCM4364 Wi-Fi | `14e4:4464` | — | **Excluded from scope.** | none |

## The three original regressions

### 1. Touch Bar drawn over the Retina panel

Most likely cause (from `gbos.cfg` and the code; confirm on the next boot with the
`wm size`/`wm density` lines in `logs/boot-N/touchbar-user10.txt`): the "bar" on screen is the `org.gbos.touchbar`
APK, a `TYPE_APPLICATION_OVERLAY` strip at the bottom of the **main** display.
It covered that part of every app. eDP-1 stayed at its native 2880x1800 mode;
no DRM resolution change was found. `touchbar-user10.sh` started it regardless
of `TOUCHBAR_OVERLAY`.

Fix: `TOUCHBAR_OVERLAY=0` by default and the script now honours it. The strip
itself still cannot show custom content until `appletbdrm` exists.

`touchbar/isolation.sh` is ready for that day (separate DRM card check); today
it reports `status=absent`, `isolated=0`. Its `wm size`/`density` guard is off.

Also fixed: `gbos_tbwatchdog` exited at once because inline comments in
`panel.conf` reached `$(( ))`.

### 2. Pointer freeze on click-and-drag

**Not diagnosed.** No log captured a stall. `touchbar/input.conf` is a libinput
file and Android uses InputFlinger, and no script installs it, so it changes
nothing. The Android side is configured by the trackpad IDC
(`Vendor_05ac_Product_027c.idc` in each boot log). Next step: reproduce the
freeze and capture `dmesg` and `dumpsys input` while it is stuck.

### 3. Linux subsystem failing to start

Cause: the runtime started with `proc`/`sys`/`dev` unmounted or mounted at the
wrong paths, no `/run` for sockets, and `DISPLAY`/`WAYLAND_DISPLAY`/`DBUS_…`
pointing at the Android side. Binaries then failed at init with "No such file or
directory" or silently had no audio/display.

Fix and documentation: `linux/integration.sh` (mount contract, env exports, DPI
per toolkit). Shared folders are mounted by `linuxd`; `linux/bridge.sh check`
reports them. The mounts and variables are
listed in `docs/INSTALL.md` under *Linux runtime*.

## Permissions

`drivers/udev/70-gbos-t2.rules` and `drivers/modprobe.d/gbos-t2.conf` are not
installed by any script, and Android has no udevd (device permissions come from
`ueventd.rc`). Treat both files as reference only. Whether apps can open the
camera and audio nodes has not been verified.

## Verifying on the machine

```sh
sh drivers/audit.sh --out /tmp/drivers.md      # must exit 0, no MISSING DRIVER
sh drivers/audio-t2.sh --check                 # speakers, mic array, jack
sh drivers/camera-t2.sh --check                # firmware + frames
sh drivers/input-freeze.sh status              # trace hooks installed?
sh touchbar/isolation.sh status --json          # width 2170, height 60, connected
```

Anything the audit reports as missing needs the kernel built with that module;
the files above only order, configure and verify it.
