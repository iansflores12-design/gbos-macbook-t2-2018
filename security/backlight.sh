#!/system/bin/sh
# gbOS86 — panel and keyboard backlight
# ---------------------------------------------------------------------------
# One owner for both lights, so a slider, a keyevent, the Touch Bar and a
# resume cannot fight each other. Powerd never writes brightness (by design);
# this script is the only place that does, and it respects the saved value.
#
#   backlight.sh status
#   backlight.sh set panel|kbd 0..100
#   backlight.sh save
#   backlight.sh restore
#   backlight.sh json
#
# Panel: /sys/class/backlight/* (appletb_backlight on the T2 is the keyboard
# strip; the panel itself is i915/amdgpu PWM or the Android brightness setting).
# Keyboard: /sys/class/leds/*kbd_backlight* or /sys/class/backlight/*kbd*.
# ---------------------------------------------------------------------------
set -u

SYS=${GBOS_SYS:-/sys}
STATE=${GBOS_STATE:-/data/local/tmp}
SAVED=$STATE/gbos-backlight.saved
LOG=${GBOS_BL_LOG:-$STATE/gbos-backlight.log}
mkdir -p "$STATE" 2>/dev/null
say() { printf '%s\n' "$*"; }
log() { say "$*"; say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }
ok() { say "  [ok]   $*"; }
warn() { say "  [warn] $*"; }

panel_nodes() {
  for p in "$SYS"/class/backlight/*; do
    [ -w "$p/brightness" ] || continue
    case "${p##*/}" in *kbd*|*appletb*) continue;; esac
    printf '%s\n' "$p"
  done
}

kbd_nodes() {
  for p in "$SYS"/class/leds/*kbd_backlight* "$SYS"/class/backlight/*kbd* "$SYS"/class/backlight/appletb_backlight; do
    [ -w "$p/brightness" ] || continue
    printf '%s\n' "$p"
  done
}

status() {
  say "== backlight"
  any=0
  for p in $(panel_nodes); do
    any=1
    say "  panel ${p##*/}: $(cat "$p/brightness" 2>/dev/null)/$(cat "$p/max_brightness" 2>/dev/null)"
  done
  [ "$any" = 0 ] && warn "no writable panel backlight node (Android brightness setting is in charge)"
  any=0
  for p in $(kbd_nodes); do
    any=1
    say "  kbd ${p##*/}: $(cat "$p/brightness" 2>/dev/null)/$(cat "$p/max_brightness" 2>/dev/null)"
  done
  [ "$any" = 0 ] && warn "no keyboard backlight node (appletb_backlight / hid_appletb_bl missing)"
  [ -f "$SAVED" ] && say "  saved: $SAVED ($(wc -l < "$SAVED" | tr -d ' ') entries)"
}

set_pct() { # $1 panel|kbd  $2 0..100
  kind=$1; v=$2
  case "$v" in ''|*[!0-9]*) say "backlight: value must be 0..100" >&2; return 2;; esac
  [ "$v" -le 100 ] || v=100
  n=0
  nodes=$( [ "$kind" = kbd ] && kbd_nodes || panel_nodes )
  for p in $nodes; do
    max=$(cat "$p/max_brightness" 2>/dev/null); max=${max:-255}
    val=$(( v * max / 100 ))
    echo "$val" > "$p/brightness" 2>/dev/null && { n=$((n+1)); log "$kind ${p##*/} -> $val/$max (${v}%)"; }
  done
  if [ "$kind" = panel ]; then
    # Android's own brightness, used by the framework and the Touch Bar slider.
    settings put system screen_brightness "$(( v * 255 / 100 ))" 2>/dev/null && log "android brightness ${v}%"
  fi
  [ "$n" -gt 0 ] || warn "no writable node for $kind"
  [ "$n" -gt 0 ]
}

save() {
  : > "$SAVED"
  for p in $(panel_nodes) $(kbd_nodes); do
    echo "$p $(cat "$p/brightness" 2>/dev/null)" >> "$SAVED"
  done
  log "saved $(wc -l < "$SAVED" | tr -d ' ') entries"
}

restore() {
  [ -f "$SAVED" ] || { warn "nothing saved"; return 1; }
  n=0
  while read -r p v; do
    [ -w "$p/brightness" ] || continue
    [ -n "$v" ] || continue
    echo "$v" > "$p/brightness" 2>/dev/null && n=$((n+1))
  done < "$SAVED"
  log "restored $n entries"
}

json() {
  pb=$(for p in $(panel_nodes); do echo "$p:$(cat "$p/brightness" 2>/dev/null)"; done | head -n 1)
  kb=$(for p in $(kbd_nodes); do echo "$p:$(cat "$p/brightness" 2>/dev/null)"; done | head -n 1)
  printf '{"panel":"%s","kbd":"%s"}\n' "${pb:-none}" "${kb:-none}"
}

case "${1:-status}" in
  status|"") status ;;
  set) set_pct "${2:-panel}" "${3:-50}" ;;
  save) save ;;
  restore) restore ;;
  json) json ;;
  *) echo "usage: backlight.sh status|set panel|kbd N|save|restore|json" >&2; exit 2 ;;
esac
