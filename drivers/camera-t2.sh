#!/system/bin/sh
# gbOS86 — T2 camera (integrated FaceTime HD)
# ---------------------------------------------------------------------------
# On the MacBookPro15,1 the camera hangs off the T2's BCE bridge as a UVC
# device. What has to be true:
#   1. apple-bce is bound and exposes the camera USB endpoint,
#   2. uvcvideo (or facetimehd on the older PCIe path) is loaded,
#   3. the ISP firmware blob is present and the sensor is released from the
#      T2's "camera off" power state,
#   4. /dev/videoN exists with a capture format,
#   5. Android's camera HAL and Linux apps can open it (video group, portal).
#
#   camera-t2.sh --check   read-only (default)
#   camera-t2.sh --apply   load modules, unbind the T2 camera power gate
#   camera-t2.sh --test    capture a frame to $GBOS_STATE/gbos-camera.jpg
#   camera-t2.sh --json    state for the Toolbox
# ---------------------------------------------------------------------------
set -u

SYS=${GBOS_SYS:-/sys}
PROC=${GBOS_PROC:-/proc}
STATE=${GBOS_STATE:-/data/local/tmp}
LOG=${GBOS_CAMERA_LOG:-$STATE/gbos-camera.log}
mkdir -p "$STATE" 2>/dev/null

say() { printf '%s\n' "$*"; }
log() { say "$*"; say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }
ok() { say "  [ok]   $*"; }
warn() { say "  [warn] $*"; }
bad() { say "  [fail] $*"; }
have() { command -v "$1" >/dev/null 2>&1; }
loaded() { [ -d "$SYS/module/$1" ] || grep -q "^$1 " "$PROC/modules" 2>/dev/null; }

camera_usb() {
  for d in "$SYS"/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    [ "$(cat "$d/idVendor")" = 05ac ] || continue
    case "$(cat "$d/idProduct" 2>/dev/null)" in
      1110|1130|1280|12*|82*) echo "${d##*/} $(cat "$d/product" 2>/dev/null)";;
    esac
  done
}

check() {
  say "== T2 camera ($(date '+%F %T'))"
  fail=0
  say "-- bridge"
  if loaded apple_bce; then ok "apple-bce loaded"; else bad "apple-bce missing: camera never enumerates"; fail=1; fi
  cam=$(camera_usb | head -n 1)
  [ -n "$cam" ] && ok "camera USB: $cam" || { bad "no Apple camera USB device (BCE camera interface off)"; fail=1; }

  say "-- driver"
  for m in uvcvideo facetimehd videodev; do
    loaded "$m" && ok "$m loaded" || warn "$m not loaded"
  done

  say "-- firmware"
  for f in /lib/firmware/facetimehd/firmware.bin /vendor/firmware/facetimehd/firmware.bin /lib/firmware/apple/camera.bin; do
    [ -f "$f" ] && ok "firmware $f ($(wc -c < "$f" 2>/dev/null) bytes)"
  done

  say "-- devices"
  n=0
  for v in /dev/video*; do
    [ -e "$v" ] || continue
    n=$((n+1))
    name=$(cat "$SYS/class/video4linux/${v##*/}/name" 2>/dev/null)
    say "  ${v##*/}: ${name:-?}"
  done
  [ "$n" -gt 0 ] && ok "$n video node(s)" || { bad "no /dev/video* (camera not ready)"; fail=1; }

  say "-- access"
  if [ -r /dev/video0 ] 2>/dev/null; then ok "/dev/video0 readable"; else warn "/dev/video0 not readable (check video group / udev)"; fi
  if have v4l2-ctl; then
    v4l2-ctl --list-formats-ext -d /dev/video0 2>/dev/null | sed -n '1,20p' | sed 's/^/  /'
  else
    warn "v4l2-ctl not installed"
  fi

  say "-- T2 power gate"
  for f in "$SYS"/bus/pci/devices/*/power/control; do
    [ -f "$f" ] || continue
    pdev=$(basename "$(dirname "$f")")
    vendor=$(cat "$SYS/bus/pci/devices/$pdev/vendor" 2>/dev/null)
    [ "$vendor" = 0x106b ] || continue
    say "  $pdev power/control=$(cat "$f" 2>/dev/null)"
  done

  say "-- result: $([ $fail = 0 ] && echo 'camera available' || echo 'camera unavailable')"
  return $fail
}

apply() {
  log "== camera apply"
  modprobe -q apple_bce 2>/dev/null && log "modprobe apple_bce" || true
  modprobe -q videodev 2>/dev/null || true
  modprobe -q uvcvideo 2>/dev/null && log "modprobe uvcvideo" || true
  modprobe -q facetimehd 2>/dev/null && log "modprobe facetimehd" || true
  # The T2 gates the camera behind a power state; runtime PM "on" on the camera
  # function keeps it from being re-suspended between open() calls.
  for f in "$SYS"/bus/usb/devices/*/power/control; do
    d=$(dirname "$f")
    [ "$(cat "$d/idVendor" 2>/dev/null)" = 05ac ] || continue
    case "$(cat "$d/idProduct" 2>/dev/null)" in 1110|1130|1280|12*|82*)
      echo on > "$f" 2>/dev/null && log "usb $(basename "$d") power/control=on" ;;
    esac
  done
  # udev permissions for Android's camera HAL and the Linux video group.
  for v in /dev/video*; do
    [ -e "$v" ] || continue
    chgrp video "$v" 2>/dev/null && chmod 0660 "$v" 2>/dev/null && log "fixed perms $v"
  done
  log "camera apply done"
  check
}

test_camera() {
  out=$STATE/gbos-camera.jpg
  say "== camera test -> $out"
  if have ffmpeg; then
    if timeout 10 ffmpeg -v error -y -f v4l2 -i /dev/video0 -frames:v 1 "$out" 2>/dev/null; then
      ok "captured $(wc -c < "$out") bytes"
    else
      bad "capture failed (device busy, wrong node or no light)"
      return 1
    fi
  elif have fswebcam; then
    fswebcam -q -d /dev/video0 "$out" && ok "captured" || bad "fswebcam failed"
  else
    warn "no ffmpeg/fswebcam to capture with"
    return 1
  fi
}

json() {
  n=0
  for v in /dev/video*; do [ -e "$v" ] && n=$((n+1)); done
  b=$(loaded apple_bce && echo true || echo false)
  printf '{"apple_bce":%s,"video_nodes":%s,"state":"%s"}\n' \
    "$b" "$n" "$([ "$n" -gt 0 ] && echo ready || echo unavailable)"
}

case "${1:---check}" in
  --check|--status|"") check ;;
  --apply) apply ;;
  --test) test_camera ;;
  --json) json ;;
  *) echo "usage: camera-t2.sh [--check|--apply|--test|--json]" >&2; exit 2 ;;
esac
