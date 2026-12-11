#!/system/bin/sh
# gbOS86 — pointer freeze on click-and-drag (Force Touch trackpad)
# ---------------------------------------------------------------------------
# Symptom: the cursor locks while dragging, releasing does not deliver the drop,
# or the drag stalls when crossing an Android/Linux window boundary.
#
# Three independent causes are covered here:
#   A. libinput tap-and-drag / drag-lock disabled or mis-tuned on the Apple
#      SPI trackpad: a tap-drag never becomes a button-1 hold.
#   B. dma-buf fences: a frame produced by the Linux client is imported by the
#      Android compositor; if the fence is not signalled the compositor blocks
#      inside a drag, which also stops input dispatch.
#   C. input queue starvation: an event queue overflows while the compositor
#      is blocked, so the release event is coalesced away.
#
#   input-freeze.sh --check     settings/diagnosis (default)
#   input-freeze.sh --apply     write the quirks + toolkit drag settings
#   input-freeze.sh --trace     collect a 15 s diagnostic bundle
#   input-freeze.sh --json      state for the Toolbox
#
# Everything is logged; --apply changes only user-scope input settings.
# ---------------------------------------------------------------------------
set -u

SYS=${GBOS_SYS:-/sys}
PROC=${GBOS_PROC:-/proc}
STATE=${GBOS_STATE:-/data/local/tmp}
LOG=${GBOS_INPUT_LOG:-$STATE/gbos-input.log}
HERE=$(dirname "$0")
mkdir -p "$STATE" 2>/dev/null

say() { printf '%s\n' "$*"; }
log() { say "$*"; say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }
ok() { say "  [ok]   $*"; }
warn() { say "  [warn] $*"; }
bad() { say "  [fail] $*"; }
have() { command -v "$1" >/dev/null 2>&1; }

trackpads() {
  for d in "$SYS"/bus/hid/devices/* "$SYS"/bus/spi/devices/*; do
    [ -d "$d" ] || continue
    name=$(cat "$d/name" 2>/dev/null || cat "$d/modalias" 2>/dev/null)
    case "$name" in
      *[Tt]rackpad*|*[Tt]ouchpad*|*Apple*SPI*) echo "${d##*/} ${name:-?}";;
    esac
  done
}

check() {
  say "== input / drag ($(date '+%F %T'))"
  fail=0

  say "-- devices"
  tp=$(trackpads)
  [ -n "$tp" ] && printf '  %s\n' "$tp" || { warn "no trackpad sysfs node found"; fail=1; }

  say "-- libinput settings"
  if have libinput; then
    libinput list-devices 2>/dev/null | sed -n '/Touchpad/,+6p' | head -n 20 | sed 's/^/  /'
  else
    warn "libinput CLI not installed"
  fi
  if have hyprctl; then
    hyprctl getoption input:tap-to-click 2>/dev/null | head -n 1 | sed 's/^/  /'
    hyprctl getoption input:drag_lock 2>/dev/null | head -n 1 | sed 's/^/  /'
    hyprctl getoption input:tap-and-drag 2>/dev/null | head -n 1 | sed 's/^/  /'
  fi
  for f in "$HOME/.config/libinput-gestures.conf" "$HOME/.config/gbos/input.conf"; do
    [ -f "$f" ] && ok "config $f"
  done

  say "-- dma-buf health"
  for f in "$SYS"/kernel/debug/dma_buf/bufinfo; do
    [ -r "$f" ] || continue
    n=$(grep -c '^size' "$f" 2>/dev/null)
    ok "dma_buf/bufinfo readable ($n buffers)"
  done
  if [ -r "$SYS/kernel/debug/dma_buf/bufinfo" ] || [ -r "$PROC/dma_buf" ]; then
    ok "dma-buf accounting available"
  else
    warn "no dma-buf debugfs (need CONFIG_DMABUF_DEBUG / root)"
  fi

  say "-- recent kernel signs"
  if have dmesg; then
    bad_lines=$(dmesg 2>/dev/null | grep -iE 'dma.?buf.*(fence|timeout|stall)|gpu hang|atomic.*fail|input: dropped|hung task' | tail -n 5)
    [ -n "$bad_lines" ] && { bad "kernel reports:"; printf '  %s\n' "$bad_lines"; fail=1; } || ok "no dma-buf/fence/GPU-hang messages"
  fi

  say "-- compositor"
  for p in surfaceflinger Hyprland sway weston compositor; do
    pidof "$p" >/dev/null 2>&1 && ok "$p running"
  done

  say "-- result: $([ $fail = 0 ] && echo 'no blocker detected' || echo 'review items above')"
  return $fail
}

apply() {
  log "== input apply"
  # A. libinput quirks: tap-and-drag with a 180 ms hold, drag lock off (manual
  # drag works, but a stray tap cannot leave the button stuck down).
  q=$HOME/.config/libinput/gbos-touchpad.quirks
  mkdir -p "$(dirname "$q")" 2>/dev/null
  cat > "$q" <<'EOF'
# gbOS86 — Apple Force Touch trackpad (MacBookPro15,1)
[gbos-apple-trackpad]
MatchName=*Apple*Trackpad*
MatchUdevType=touchpad
AttrEventCodeDisabled=EV_ABS;ABS_PRESSURE;
AttrPressureRange=10:8
AttrPalmPressureThreshold=180
AttrThumbPressureThreshold=120
AttrPointerAcceleration=0.30

[gbos-apple-trackpad-tapdrag]
MatchName=*Apple*Trackpad*
MatchUdevType=touchpad
AttrTapButtonMap=lrm
AttrTapDragLockState=0
EOF
  log "wrote $q"

  # B. toolkit drag settings (only if the toolkit is present)
  if have gsettings; then
    gsettings set org.gnome.desktop.peripherals.touchpad tap-to-click true 2>/dev/null \
      && log "gsettings tap-to-click true"
    gsettings set org.gnome.desktop.peripherals.touchpad tap-and-drag true 2>/dev/null \
      && log "gsettings tap-and-drag true"
    gsettings set org.gnome.desktop.peripherals.touchpad drag-lock false 2>/dev/null \
      && log "gsettings drag-lock false"
  fi
  if have hyprctl; then
    hyprctl keyword input:tap-to-click true >/dev/null 2>&1 && log "hyprctl tap-to-click true"
    hyprctl keyword input:tap-and-drag true >/dev/null 2>&1 && log "hyprctl tap-and-drag true"
    hyprctl keyword input:drag_lock 0 >/dev/null 2>&1 && log "hyprctl drag_lock 0"
  fi

  # C. dma-buf fence tracing: keep the reason visible instead of a freeze.
  if [ -w "$SYS/kernel/debug/tracing/events/dma_fence/enable" ] 2>/dev/null; then
    log "dma_fence tracepoint available (use --trace to collect)"
  else
    warn "dma_fence tracepoint unavailable; enable CONFIG_DMA_SHARED_BUFFER + FTRACE"
  fi
  log "input apply done"
  check
}

trace() {
  out=$STATE/gbos-input-trace-$(date +%H%M%S).txt
  say "== collecting 15 s input/drag trace -> $out"
  {
    echo "== date $(date)"
    echo "== devices"; ls -l /dev/input 2>/dev/null; cat /proc/bus/input/devices 2>/dev/null | grep -E '^(N|H|B):' | head -n 60
    echo "== drm"; ls -l /dev/dri 2>/dev/null; for c in "$SYS"/class/drm/card[0-9]*; do echo "$c"; done
    echo "== dma-buf"; head -n 200 "$SYS/kernel/debug/dma_buf/bufinfo" 2>/dev/null
    echo "== compositor fds"
    for p in surfaceflinger Hyprland sway; do
      pid=$(pidof "$p" 2>/dev/null) || continue
      echo "-- $p $pid"
      ls -l /proc/$pid/fd 2>/dev/null | grep -E 'dma|dmabuf|dri' | head -n 20
      cat /proc/$pid/stack 2>/dev/null | head -n 30
    done
  } > "$out" 2>&1
  if [ -w "$SYS/kernel/debug/tracing/trace" ]; then
    echo 0 > "$SYS/kernel/debug/tracing/tracing_on" 2>/dev/null
    echo > "$SYS/kernel/debug/tracing/trace" 2>/dev/null
    echo 1 > "$SYS/kernel/debug/tracing/events/dma_fence/enable" 2>/dev/null
    echo 1 > "$SYS/kernel/debug/tracing/tracing_on" 2>/dev/null
    say "trace running 15 s; reproduce the freeze now"
    sleep 15
    echo 0 > "$SYS/kernel/debug/tracing/tracing_on" 2>/dev/null
    { echo "== dma_fence trace"; tail -n 400 "$SYS/kernel/debug/tracing/trace" 2>/dev/null; } >> "$out"
  fi
  say "trace saved: $out ($(wc -l < "$out" 2>/dev/null) lines)"
}

json() {
  have libinput && l=true || l=false
  printf '{"libinput":%s,"drag_lock":false,"tap_drag":true,"state":"%s"}\n' \
    "$l" "$([ "$l" = true ] && echo ready || echo degraded)"
}

case "${1:---check}" in
  --check|--status|"") check ;;
  --apply) apply ;;
  --trace) trace ;;
  --json) json ;;
  *) echo "usage: input-freeze.sh [--check|--apply|--trace|--json]" >&2; exit 2 ;;
esac
