#!/system/bin/sh
# gbOS86 — Touch Bar watchdog / recovery
# ---------------------------------------------------------------------------
# The T2 can drop the OLED connector on lid close, suspend, a bridgeOS glitch or
# an appletbdrm reload. This loop keeps the bar healthy without touching the
# main display:
#
#   * every WATCHDOG_INTERVAL it re-runs isolation.sh (no-op when healthy),
#   * if the connector vanished it reloads hid_appletb_* / appletbdrm (bounded),
#   * if the connector came back it restarts the renderer and re-applies the
#     2170x60 mode,
#   * it detects a suspend/resume transition (/sys/power/state or a gap in the
#     monotonic clock) and re-arms after resume,
#   * it gives up after WATCHDOG_MAX_RESTARTS and writes a clear reason for the
#     UI instead of silently dying.
#
#   watchdog.sh            run in the foreground (init service)
#   watchdog.sh --once     a single health check, exit 0 healthy / 1 degraded
#   watchdog.sh --resume   force the post-resume re-arm path once
# Log: $GBOS_STATE/gbos-touchbar-watchdog.log (default /data/local/tmp).
# ---------------------------------------------------------------------------
set -u

G=${GBOS_G:-/postinstall/gbos}
HERE=${GBOS_TOUCHBAR_DIR:-$G/touchbar}
ISO=$HERE/isolation.sh
CONF=$HERE/panel.conf
STATE=${GBOS_STATE:-/data/local/tmp}
LOG=${GBOS_TB_WATCHDOG_LOG:-$STATE/gbos-touchbar-watchdog.log}
HB=$STATE/gbos-touchbar.heartbeat
MODEL=$STATE/gbos-touchbar.drm
mkdir -p "$STATE" 2>/dev/null

# KEY=value, ignoring inline "# comment", surrounding blanks and quotes: a raw
# value such as "5   # seconds" aborts $(( )) in mksh and killed the watchdog.
conf() { # conf KEY DEFAULT
  _v=$(sed -n "s/^$1=//p" "$CONF" 2>/dev/null | tail -n 1 | tr -d '\r' \
       | sed -e 's/[[:space:]][[:space:]]*#.*$//' -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/')
  [ -n "${_v:-}" ] && printf '%s' "$_v" || printf '%s' "$2"
}
INTERVAL=$(conf WATCHDOG_INTERVAL 5)
MAXR=$(conf WATCHDOG_MAX_RESTARTS 8)
RELOAD=$(conf WATCHDOG_RELOAD_MODULES 1)
RENDERER=$(conf RENDERER_CMD "")

log() { echo "$(date '+%F %T') $*" | tee -a "$LOG" 2>/dev/null; }
DRM=${GBOS_DRM:-${GBOS_SYS:-/sys}/class/drm}

present() { grep -q '^connector=.' "$MODEL" 2>/dev/null; }

# Connector list plus status: isolation.sh only needs to run when this changes.
topology() {
  for s in "$DRM"/card*-*/status; do
    [ -f "$s" ] && printf '%s=%s;' "${s%/status}" "$(cat "$s" 2>/dev/null)"
  done
}

reload_modules() {
  [ "$RELOAD" = 1 ] || return 1
  log "watchdog: reloading Touch Bar modules"
  for m in hid_appletb_bl hid_appletb_kbd appletbdrm; do
    modprobe -q "$m" 2>/dev/null
  done
  sleep 1
}

restart_renderer() {
  # The Android overlay draws on the main display, not on the strip, so it is
  # never (re)started from here. Only a KMS renderer for the strip is.
  [ -n "${RENDERER:-}" ] || return 0
  log "watchdog: restarting renderer: $RENDERER"
  sh -c "$RENDERER" >/dev/null 2>&1 &
}

check() { # 0 = policy satisfied (including "no strip connector on this kernel")
  sh "$ISO" apply >/dev/null 2>&1
  rc=$?
  [ $rc -eq 0 ] || { log "watchdog: isolation rc=$rc"; return 1; }
  : > "$HB" 2>/dev/null
  return 0
}

resume_rearm() {
  log "watchdog: resume/re-arm"
  reload_modules
  sh "$ISO" apply >/dev/null 2>&1
  restart_renderer
}

if [ "${1:-}" = --resume ]; then
  resume_rearm
  check || exit 1
  exit 0
fi
if [ "${1:-}" = --once ]; then
  check && { echo "touchbar: healthy"; exit 0; }
  echo "touchbar: degraded (see $LOG)"; exit 1
fi

log "== touchbar watchdog start (interval ${INTERVAL}s, max restarts $MAXR)"
restarts=0
seen=0          # the strip connector existed at least once since start
last_topo=unset
last_uptime=$(cut -d' ' -f1 /proc/uptime 2>/dev/null || echo 0)
while :; do
  now_uptime=$(cut -d' ' -f1 /proc/uptime 2>/dev/null || echo 0)
  gap=$(( ${now_uptime%.*} - ${last_uptime%.*} ))
  if [ "$gap" -lt 0 ] || [ "$gap" -gt $((INTERVAL * 6)) ]; then
    log "watchdog: suspend detected (gap ${gap}s)"
    [ "$seen" = 1 ] && resume_rearm
    last_topo=unset
  fi
  last_uptime=$now_uptime

  topo=$(topology)
  if [ "$topo" != "$last_topo" ]; then
    check && last_topo=$topo
    if present; then
      [ "$seen" = 1 ] || restart_renderer
      seen=1; restarts=0
    fi
  fi
  # The strip was there and vanished: bounded recovery. If it never existed
  # (appletbdrm not built) there is nothing to recover and we just wait.
  if [ "$seen" = 1 ] && ! present && [ "$restarts" -lt "$MAXR" ]; then
    restarts=$((restarts + 1))
    log "watchdog: strip connector lost (attempt $restarts/$MAXR)"
    resume_rearm
    last_topo=unset
    [ "$restarts" -lt "$MAXR" ] || echo unavailable > "$STATE/gbos-touchbar.unavailable" 2>/dev/null
  fi
  sleep "$INTERVAL"
done
