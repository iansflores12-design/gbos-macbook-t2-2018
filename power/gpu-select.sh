#!/system/bin/sh
# gbOS86 — GPU selector (Intel UHD 630 iGPU / AMD Radeon Pro dGPU)
# ---------------------------------------------------------------------------
# The dGPU is the biggest idle drain on this laptop. This picks the render
# device and gates the unused one:
#
#   igpu  Intel only: dGPU in D3cold (runtime PM), DRI_PRIME=0, lowest draw.
#   dgpu  AMD active: dGPU power/control=on, PRIME render offload available.
#   auto  dGPU gated while on battery, available while on AC.
#
#   gpu-select.sh status          current card, driver, users, PRIME hint
#   gpu-select.sh set igpu|dgpu|auto
#   gpu-select.sh apps            processes holding a DRM render node
#   gpu-select.sh json            state for the Toolbox
#
# Persisted in /data/local/tmp/gbos-gpu (survives the session, re-applied by
# the boot service). Never changes the display: both GPUs stay bound; only
# power and the default render node change.
# ---------------------------------------------------------------------------
set -u

SYS=${GBOS_SYS:-/sys}
PROC=${GBOS_PROC:-/proc}
STATE=${GBOS_STATE:-/data/local/tmp}
PREF=$STATE/gbos-gpu
LOG=${GBOS_GPU_LOG:-$STATE/gbos-gpu.log}
mkdir -p "$STATE" 2>/dev/null
say() { printf '%s\n' "$*"; }
log() { say "$*"; say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }

find_gpus() { # prints: card driver vendor:device
  for c in "$SYS"/class/drm/card[0-9]*; do
    [ -d "$c" ] || continue
    case ${c##*/} in card*-*) continue;; esac
    dev=$c/device
    drv=$(readlink "$dev/driver" 2>/dev/null); drv=${drv##*/}
    ven=$(cat "$dev/vendor" 2>/dev/null); id=$(cat "$dev/device" 2>/dev/null)
    case "$drv" in i915|xe) kind=intel;; amdgpu|radeon) kind=amd;; *) kind=${drv:-none};; esac
    printf '%s %s %s %s:%s\n' "${c##*/}" "$kind" "${drv:--}" "${ven:-?}" "${id:-?}"
  done
}

on_ac() {
  for p in "$SYS"/class/power_supply/*; do
    [ "$(cat "$p/type" 2>/dev/null)" = Mains ] && { [ "$(cat "$p/online" 2>/dev/null)" = 1 ] && return 0 || return 1; }
  done
  return 0
}

set_card_power() { # $1 card  $2 on|auto
  dev=$SYS/class/drm/$1/device
  [ -w "$dev/power/control" ] || return 1
  echo "$2" > "$dev/power/control" 2>/dev/null || return 1
  # Force the runtime state too: control=auto alone leaves an already-active
  # device awake until it idles, which is exactly the drain we are avoiding.
  if [ "$2" = auto ] && [ -w "$dev/power/runtime_status" ]; then
    echo "suspended" > "$dev/power/runtime_status" 2>/dev/null || true
  fi
  return 0
}

apply() {
  mode=${1:-$(cat "$PREF" 2>/dev/null || echo auto)}
  case "$mode" in igpu|dgpu|auto) ;; *) say "gpu: bad mode $mode" >&2; return 2;; esac
  igpu=$(find_gpus | awk '$2=="intel"{print $1; exit}')
  dgpu=$(find_gpus | awk '$2=="amd"{print $1; exit}')
  log "== gpu apply mode=$mode igpu=${igpu:-none} dgpu=${dgpu:-none} ac=$(on_ac && echo yes || echo no)"

  [ -n "${igpu:-}" ] && { set_card_power "$igpu" on && log "igpu $igpu power=on"; }
  case "$mode" in
    igpu) [ -n "${dgpu:-}" ] && { set_card_power "$dgpu" auto && log "dgpu $dgpu power=auto (gated)"; }
          echo 0 > "$STATE/gbos-prime" 2>/dev/null ;;
    dgpu) [ -n "${dgpu:-}" ] && { set_card_power "$dgpu" on && log "dgpu $dgpu power=on"; }
          echo 1 > "$STATE/gbos-prime" 2>/dev/null ;;
    auto) if on_ac; then [ -n "${dgpu:-}" ] && { set_card_power "$dgpu" on && log "dgpu $dgpu power=on (AC)"; }
          else [ -n "${dgpu:-}" ] && { set_card_power "$dgpu" auto && log "dgpu $dgpu power=auto (battery)"; }; fi ;;
  esac
  echo "$mode" > "$PREF" 2>/dev/null
  # Wayland/X clients read DRI_PRIME; write it where Linux apps inherit it.
  envf=$STATE/gbos-gpu.env
  if [ "$mode" = dgpu ] || { [ "$mode" = auto ] && on_ac; }; then echo "DRI_PRIME=1" > "$envf"
  else echo "DRI_PRIME=0" > "$envf"; fi
  grep -q '^DRI_PRIME=' /data/gbos-linux/rootfs/etc/environment 2>/dev/null || \
    echo "DRI_PRIME=$(sed 's/DRI_PRIME=//' "$envf")" >> /data/gbos-linux/rootfs/etc/environment 2>/dev/null || true
  log "gpu: mode $mode applied"
  status
}

status() {
  say "== GPU"
  pref=$(cat "$PREF" 2>/dev/null || echo auto)
  say "  preference: $pref"
  say "  power: $(on_ac && echo AC || echo battery)"
  find_gpus | while read -r card kind drv ids; do
    dev=$SYS/class/drm/$card/device
    ctl=$(cat "$dev/power/control" 2>/dev/null)
    st=$(cat "$dev/power/runtime_status" 2>/dev/null)
    say "  $card: $kind ($drv, $ids) control=${ctl:--} status=${st:--}"
  done
  say "  active render node: $(ls /dev/dri/renderD* 2>/dev/null | head -n 1)"
  n=$(apps | wc -l | tr -d ' ')
  say "  processes on a render node: $n"
}

apps() {
  for f in /dev/dri/renderD* /dev/dri/card*; do
    [ -e "$f" ] || continue
    for p in "$PROC"/[0-9]*; do
      [ -e "$p/fd" ] || continue
      for fd in "$p"/fd/*; do
        tgt=$(readlink "$fd" 2>/dev/null) || continue
        [ "$tgt" = "$f" ] || continue
        name=$(cat "$p/comm" 2>/dev/null)
        say "  ${p##*/} $name $f"
        break 2
      done
    done
  done
}

json() {
  pref=$(cat "$PREF" 2>/dev/null || echo auto)
  g=$(find_gpus | tr '\n' ';' | sed 's/"/\\"/g')
  printf '{"preference":"%s","ac":%s,"gpus":"%s"}\n' "$pref" "$(on_ac && echo true || echo false)" "$g"
}

case "${1:-status}" in
  status|"") status ;;
  set) apply "${2:-auto}" ;;
  apps) apps ;;
  json) json ;;
  *) echo "usage: gpu-select.sh status|set igpu|dgpu|auto|apps|json" >&2; exit 2 ;;
esac
