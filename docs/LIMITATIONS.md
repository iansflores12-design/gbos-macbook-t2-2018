# Limitations and open items

Honest list of what could not be verified here and what depends on hardware or
kernel support. Nothing in this section is silently "fixed".

## Findings from the real boot logs (2026-12-08, boot-1 to boot-23)

* **Suspend is aborted by the Touch Bar HID.** `usbhid 7-6:1.0: suspend error -5`
  precedes `Some devices failed to suspend` in boot-18, 21 and 23 (`05ac:8302`,
  bound to `hid-appletb-kbd`). Not patched: the clean fix is in the kernel
  module. Experiment to run on the machine, as root, before suspending:
  `modprobe -r hid_appletb_kbd` (undo with `modprobe hid_appletb_kbd`). The Esc
  key lives on that strip and may stop working or go dark during the test.
* boot-20 ends at `PM: suspend entry` with no exit. Cause not established.
* One `amdgpu ... failed to resume async: error -22` and several Thunderbolt
  `xhci_hcd ... failed to resume: -19` also appear across the boots.
* **Touch Bar OLED needs `appletbdrm`** built against `6.18.21-gbos-whl` (same
  config and `Module.symvers`; see `modules/lib/modules/*/gbos-build-id`). The
  kernel tree is not on this volume.
* **Shared files** are the folders `linuxd` already mounts (Download, Documents,
  Pictures, Music, Movies, Videos of user 10, read from its strings; no source
  here). Not verified on the device: check `logs/boot-N/bridge.txt` after opening
  Linux, then create and edit a file from both sides. The container uses app id
  10231, not user 10's 1010231, and that access path is untested. The rest of the
  Linux home is not visible to Android.
* `security/suspend.sh --arm` writes systemd sleep hooks, which Android never runs.

## Native Toolbox (2.0): compiled, not rendered

* It builds, signs with the same key as the installed 1.0 (so `pm install -r`
  updates it) and its commands and state paths match the daemon
  (`tools/test/toolbox-native.sh`). It has **not** been opened on a screen: no
  emulator or device was available, so layout, colours and touch targets are
  unverified. If it misbehaves, put `.repair-backup-20261211/gbos-toolbox-webview-v1.apk`
  back in `apps/`.
* `touchbar.unmap` (remove a per-app layout) is not implemented by the daemon, so
  the app does not offer it.
* The old app drew the GPU state from fields the daemon never sends; the native
  one reads the real ones (`power.gpu.preference`, `power.gpu.gpus`).

## Not verified on hardware

This work was done off-device. The artifacts build, parse and pass their
self-tests, but the following need a real MacBookPro15,1 running gbOS:

* Touch Bar: separate DRM card, 2170×60 modeset, 1:1 touch mapping, focus
  isolation, suspend/lid recovery, watchdog restarts.
* Audio: speaker/mic/jack routing through CS42L83 and clean switching on
  headphone/USB/Bluetooth connect.
* Camera: firmware load and frames from the T2 UVC camera.
* Drag-and-drop freeze: the trace recipe (`drivers/input-freeze.sh trace`) has
  not been run during an actual stall, so the fence/queue responsible is
  inferred, not observed.
* Suspend/resume, backlight and the lock screen on wake.
* Touch ID: requires `t2_sep_transport` and a working SEP mailbox; if absent the
  UI reports `hardware:false` and only PIN unlocks.
* GPU switching and adaptive charging: both degrade to "not supported" when the
  sysfs nodes are absent (`charge.sh` reports `hardware:false`), and neither has
  been exercised on the AMD/Intel pair.

## Known limits by design

* **Face unlock is convenience, not security.** It is a low-frequency appearance
  descriptor with a ±1 px shift-tolerant cosine match, no liveness detection and
  no IR. A photo held to the camera may pass. PIN/Touch ID remain required for
  sensitive actions, and enrolling a face does not weaken the PIN.
* **Adaptive charging** only does what the EC/driver exposes. If the machine
  cannot cap charge in firmware, the script reports `hardware:false` and the UI
  says so instead of pretending to protect the battery.
* **Wi-Fi is out of scope** for the driver audit, as requested. Its modules are
  explicitly excluded rather than reported as broken.
* **GPU selection** changes the render offload preference through the existing
  power path; it does not hot-unbind the GPU the compositor is currently using.
  Switching while a GL app runs may require restarting that app, and the UI says
  so.
* **Touch Bar renderer**: nothing in this tree draws on the OLED. The APK is an
  optional overlay on the main display (`TOUCHBAR_OVERLAY=1`).
* **Themed icon colour** comes from the system accent (`theme_customization_overlay_packages`, `accent_color`, the enabled colour overlay or `persist.sys.theme.accent`). If the installed Android build exposes none of them, the tint falls back to a neutral grey and the UI says so; it is a tint, not a real adaptive/monochrome layer, because the launcher's icon cache is not modified. `.webp` icon import needs an image decoder. `tools/linux/gbos-icon` uses
  ImageMagick or ffmpeg when present; without either it reports the missing
  encoder instead of writing a broken icon. `.png`, `.svg` and multi-resolution
  `.ico` are handled natively.
* **Subsystem update** replaces the rootfs payload; running Linux apps are
  stopped first. User files in the shared space and home are preserved, but a
  running session is not migrated.

## Environment notes

* No Pillow in this environment; `faceid.py` and the logo pipeline use numpy +
  ffmpeg/sips, so no extra dependency is needed on the target.
* Both APKs are signed with a local debug key. A production image should sign
  with the platform key so the overlays keep their permissions across updates.
* The MCP server is a development tool (Node 18+); it is not part of the image.
