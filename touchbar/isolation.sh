#!/system/bin/sh
# gbOS86 — Touch Bar isolation (Apple T2, 2170x60)
# ---------------------------------------------------------------------------
# Keeps the Touch Bar DRM connector out of the main compositor and protects the
# 15" Retina panel: geometry, HiDPI scaling and refresh rate must not change
# when the bar starts.
#
#   isolation.sh apply      discover, enforce policy, snapshot the main display
#   isolation.sh check      report state, exit 1 if the policy is violated
#   isolation.sh restore    put back wm size/density if the bar changed them
#   isolation.sh geometry   print "WxH" of the panel from panel.conf
#   isolation.sh status     one JSON object (used by the Toolbox backend)
#
# Environment: GBOS_SYS (fake /sys for tests), GBOS_DRM (fake /sys/class/drm),
#              GBOS_STATE (state dir, default /data/local/tmp),
#              GBOS_CMD (fake command runner for tests: "$GBOS_CMD wm size").
# Never writes to the Retina connector. Exit 0 = policy satisfied.
# ---------------------------------------------------------------------------
set -u

G=${GBOS_G:-/postinstall/gbos}
HERE=${GBOS_TOUCHBAR_DIR:-$G/touchbar}
CONF=$HERE/panel.conf
SYS=${GBOS_SYS:-/sys}
DRM=${GBOS_DRM:-$SYS/class/drm}
STATE=${GBOS_STATE:-/data/local/tmp}
LOG=${GBOS_TB_ISOLATION_LOG:-$STATE/gbos-touchbar-isolation.log}
MODEL_FILE=$STATE/gbos-touchbar.drm
SNAP=$STATE/gbos-display.snapshot

say() { printf '%s\n' "$*"; }
log() { say "$*"; [ -n "${LOG:-}" ] && say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }

# KEY=value, ignoring inline "# comment", surrounding blanks and quotes: a raw
# value such as "5   # seconds" aborts $(( )) in mksh and killed the watchdog.
conf() { # conf KEY DEFAULT
  _v=$(sed -n "s/^$1=//p" "$CONF" 2>/dev/null | tail -n 1 | tr -d '\r' \
       | sed -e 's/[[:space:]][[:space:]]*#.*$//' -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/')
  [ -n "${_v:-}" ] && printf '%s' "$_v" || printf '%s' "$2"
}

run() { # run a system command through the test hook when set
  if [ -n "${GBOS_CMD:-}" ]; then "$GBOS_CMD" "$@"; else "$@"; fi
}

PW=$(conf PANEL_WIDTH 2170)
PH=$(conf PANEL_HEIGHT 60)
DRV_MATCH=$(conf TB_DRIVER_MATCH "")
CONN_MATCH=$(conf TB_CONNECTOR_MATCH "")
REQ_SEP=$(conf TB_REQUIRE_SEPARATE_CARD 1)
GUARD_SIZE=$(conf GUARD_RO_WM_SIZE 0)
GUARD_DENSITY=$(conf GUARD_WM_DENSITY 0)

# --- discovery ------------------------------------------------------------

card_driver() { # card dir -> driver basename
  _d=$(readlink "$1/device/driver" 2>/dev/null) || _d=
  [ -n "$_d" ] || _d=$(cat "$1/device/uevent" 2>/dev/null | sed -n 's/^DRIVER=//p')
  printf '%s' "${_d##*/}"
}

matches() { # matches TEXT PATTERN("a|b")
  [ -n "${2:-}" ] || return 1
  printf '%s' "$1" | tr 'A-Z' 'a-z' | grep -Eq "$(printf '%s' "$2" | tr 'A-Z' 'a-z')"
}

# Prints: "<card> <connector> <status> <driver> <modes>" for the Touch Bar.
find_touchbar() {
  for c in "$DRM"/card[0-9]*; do
    [ -d "$c" ] || continue
    case ${c##*/} in card*-*) continue;; esac
    drv=$(card_driver "$c")
    cd_=$(basename "$c")
    for s in "$c"/card*-*/status; do
      [ -f "$s" ] || continue
      conn_dir=${s%/status}
      conn=${conn_dir##*/}
      st=$(cat "$s" 2>/dev/null)
      if matches "$conn" "$CONN_MATCH" || matches "$drv" "$DRV_MATCH"; then
        modes=$(tr '\n' ',' < "$conn_dir/modes" 2>/dev/null | sed 's/,$//')
        echo "$cd_ $conn ${st:-unknown} ${drv:-none} ${modes:-}"
      fi
    done
  done
}

# Primary (Retina) display: the connected connector of a non-Touch-Bar card.
find_primary() {
  for c in "$DRM"/card[0-9]*; do
    [ -d "$c" ] || continue
    case ${c##*/} in card*-*) continue;; esac
    drv=$(card_driver "$c")
    matches "$drv" "$DRV_MATCH" && continue
    cd_=$(basename "$c")
    for s in "$c"/card*-*/status; do
      [ -f "$s" ] || continue
      [ "$(cat "$s" 2>/dev/null)" = connected ] || continue
      conn_dir=${s%/status}
      echo "$cd_ ${conn_dir##*/} $(cat "$conn_dir/modes" 2>/dev/null | head -n 1)"
      return 0
    done
  done
  return 1
}

# --- main-display guard ---------------------------------------------------

# Taken afresh on every apply: a snapshot kept across boots would revert the
# display size the user later picked in Settings.
snapshot_display() {
  [ "$GUARD_SIZE" = 1 ] || [ "$GUARD_DENSITY" = 1 ] || return 0
  _size=$(run wm size 2>/dev/null | sed -n 's/^Physical size: //p' | head -n 1)
  _ovr=$(run wm size 2>/dev/null | sed -n 's/^Override size: //p' | head -n 1)
  _dens=$(run wm density 2>/dev/null | sed -n 's/^Physical density: //p' | head -n 1)
  _dovr=$(run wm density 2>/dev/null | sed -n 's/^Override density: //p' | head -n 1)
  {
    echo "size=${_size:-}"
    echo "size_override=${_ovr:-}"
    echo "density=${_dens:-}"
    echo "density_override=${_dovr:-}"
  } > "$SNAP" 2>/dev/null
  log "guard: snapshot ${_size:-?} @ ${_dens:-?} -> $SNAP"
}

# Reverts any override the bar (or the compositor) added. Never resets a
# physical value: only clears "Override" entries that were not there before.
restore_display() {
  [ -f "$SNAP" ] || return 0
  [ "$GUARD_SIZE" = 1 ] || [ "$GUARD_DENSITY" = 1 ] || return 0
  base_ovr=$(sed -n 's/^size_override=//p' "$SNAP")
  base_dovr=$(sed -n 's/^density_override=//p' "$SNAP")
  now_ovr=$(run wm size 2>/dev/null | sed -n 's/^Override size: //p' | head -n 1)
  now_dovr=$(run wm density 2>/dev/null | sed -n 's/^Override density: //p' | head -n 1)
  rc=0
  if [ "$GUARD_SIZE" = 1 ] && [ -n "${now_ovr:-}" ] && [ "${now_ovr:-}" != "${base_ovr:-}" ]; then
    if [ -n "${base_ovr:-}" ]; then run wm size "$base_ovr" >/dev/null 2>&1
    else run wm size reset >/dev/null 2>&1; fi
    log "guard: reverted resolution override ${now_ovr} (was ${base_ovr:-none})"
    rc=1
  fi
  if [ "$GUARD_DENSITY" = 1 ] && [ -n "${now_dovr:-}" ] && [ "${now_dovr:-}" != "${base_dovr:-}" ]; then
    if [ -n "${base_dovr:-}" ]; then run wm density "$base_dovr" >/dev/null 2>&1
    else run wm density reset >/dev/null 2>&1; fi
    log "guard: reverted density override ${now_dovr} (was ${base_dovr:-none})"
    rc=1
  fi
  return $rc
}

# --- enforcement ----------------------------------------------------------

apply() {
  mkdir -p "$STATE" 2>/dev/null
  [ -n "${LOG:-}" ] && : >> "$LOG" 2>/dev/null
  log "== touchbar isolation $(date '+%F %T')"
  TB=$(find_touchbar | head -n 1)
  PRIM=$(find_primary)
  if [ -z "${TB:-}" ]; then
    # Not a failure: without appletbdrm there is no DRM connector at all and the
    # strip stays in firmware key mode. Nothing is isolated, so say so.
    log "tb: no DRM connector (appletbdrm not loaded); strip in firmware key mode, main display untouched"
    printf 'card=\nconnector=\nstatus=absent\nwidth=%s\nheight=%s\nisolated=0\nreason=no-drm-driver\n' "$PW" "$PH" > "$MODEL_FILE"
    return 0
  fi
  set -- $TB
  CARD=$1; CONN=$2; STAT=$3; TDRV=$4; MODES=${5:-}
  log "tb: $CARD/$CONN status=$STAT driver=$TDRV modes=$MODES"

  # 1. Native geometry. A connector exposing a non-native mode list is noise
  #    from tinyDRM; we only accept a 60 px-high mode and report the rest.
  OK_GEOM=0
  for m in $(printf '%s' "$MODES" | tr ',' ' '); do
    case "$m" in "${PW}x${PH}") OK_GEOM=1;; esac
  done
  if [ "$OK_GEOM" = 1 ]; then log "tb: native geometry ${PW}x${PH} present"
  else log "tb: WARNING no ${PW}x${PH} mode (modes: ${MODES:-none}); forcing via modetest if available"; fi

  # 2. Separate card from the Retina panel.
  SEP=0
  if [ -n "${PRIM:-}" ]; then
    set -- $PRIM
    PCARD=$1; PCONN=$2
    [ "$CARD" != "$PCARD" ] && SEP=1
    log "primary: $PCARD/$PCONN (never written)"
  else
    log "primary: no connected non-touchbar connector found"
  fi
  if [ "$REQ_SEP" = 1 ] && [ "$SEP" = 0 ] && [ -n "${PRIM:-}" ]; then
    log "tb: POLICY VIOLATION: Touch Bar shares $CARD with the primary display; refusing to attach it to the compositor"
    printf 'card=%s\nconnector=%s\nstatus=%s\nwidth=%s\nheight=%s\nisolated=0\nreason=shared-card\n' \
      "$CARD" "$CONN" "$STAT" "$PW" "$PH" > "$MODEL_FILE"
    return 2
  fi

  # 3. Set the tb connector's mode without touching the Retina CRTC. modetest
  #    is optional: without it the connector keeps whatever tinyDRM set (60 px).
  if [ "$OK_GEOM" = 1 ] && command -v modetest >/dev/null 2>&1 && [ "${GBOS_TB_SET_MODE:-0}" = 1 ]; then
    modetest -D "${CARD#card}" -s "$CONN@${PW}x${PH}" >/dev/null 2>&1 \
      && log "tb: mode set with modetest" || log "tb: modetest failed (kept tinyDRM mode)"
  fi

  snapshot_display

  # 4. Record the model for the renderer/bridge/Toolbox.
  printf 'card=%s\nconnector=%s\nstatus=%s\ndriver=%s\nwidth=%s\nheight=%s\nisolated=%s\nprimary=%s\n' \
    "$CARD" "$CONN" "$STAT" "$TDRV" "$PW" "$PH" "$SEP" "${PRIM:-none}" > "$MODEL_FILE"

  # 5. Guard the Retina geometry after the bar attaches.
  restore_display || true
  log "tb: isolated (card $CARD, ${PW}x${PH}); model -> $MODEL_FILE"
  return 0
}

status_json() {
  # shellcheck disable=SC2086
  w=$(conf PANEL_WIDTH 2170); h=$(conf PANEL_HEIGHT 60)
  tb=$(cat "$MODEL_FILE" 2>/dev/null | tr '\n' ' ')
  prim=$(find_primary 2>/dev/null | head -n 1)
  printf '{"panel":{"width":%s,"height":%s},"touchbar":"%s","primary":"%s"}\n' \
    "$w" "$h" "$(printf '%s' "$tb" | sed 's/"/\\"/g')" "$(printf '%s' "$prim" | sed 's/"/\\"/g')"
}

case "${1:-apply}" in
  apply) apply ;;
  check)  apply >/dev/null; rc=$?; say "isolation: rc=$rc"; exit $rc ;;
  restore) restore_display; exit $? ;;
  geometry) echo "${PW}x${PH}" ;;
  status) status_json ;;
  *) echo "usage: isolation.sh apply|check|restore|geometry|status" >&2; exit 2 ;;
esac
