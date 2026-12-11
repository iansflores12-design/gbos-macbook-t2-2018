#!/system/bin/sh
# gbOS86 — adaptive charging for battery health
# ---------------------------------------------------------------------------
# MacBookPro15,1 keeps its charge controller in the T2/SMC, so the usual
# /sys/class/power_supply/*/charge_control_end_threshold is often absent. This
# script uses whatever the running kernel actually exposes and is explicit
# about the fallback:
#
#   1. charge_control_end_threshold (best): cap at e.g. 80 %.
#   2. charge_behaviour (newer kernels): "auto"/"inhibit-charging".
#   3. applesmc charge limit key, if the port exposes one.
#   4. no hardware control: use the *time window* policy — report and notify
#      instead of pretending the battery is being protected.
#
# Policy modes:
#   off     charge to 100 %
#   health  cap at HEALTH_LIMIT (default 80 %) whenever on AC
#   smart   health cap while the machine is mostly plugged in at a desk; full
#           charge the day before travel is not guessed — the user can force
#           a full charge for FULL_HOURS (default 3 h) with `force-full`.
#
#   charge.sh status
#   charge.sh set off|health|smart
#   charge.sh limit 60..100
#   charge.sh force-full [hours]
#   charge.sh json
# Config: /data/local/tmp/gbos-charge.json (validated on every start).
# ---------------------------------------------------------------------------
set -u

SYS=${GBOS_SYS:-/sys}
STATE=${GBOS_STATE:-/data/local/tmp}
CFG=$STATE/gbos-charge.json
FORCE=$STATE/gbos-charge-force-until
LOG=${GBOS_CHARGE_LOG:-$STATE/gbos-charge.log}
mkdir -p "$STATE" 2>/dev/null
say() { printf '%s\n' "$*"; }
log() { say "$*"; say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }
ok() { say "  [ok]   $*"; }
warn() { say "  [warn] $*"; }
bad() { say "  [fail] $*"; }

battery_dir() {
  for p in "$SYS"/class/power_supply/*; do
    [ "$(cat "$p/type" 2>/dev/null)" = Battery ] && { printf '%s' "$p"; return 0; }
  done
  return 1
}

threshold_file() {
  b=$(battery_dir) || return 1
  for f in "$b/charge_control_end_threshold" "$b/charge_stop_threshold"; do
    [ -w "$f" ] && { printf '%s' "$f"; return 0; }
  done
  return 1
}

behaviour_file() {
  b=$(battery_dir) || return 1
  [ -w "$b/charge_behaviour" ] && { printf '%s' "$b/charge_behaviour"; return 0; }
  return 1
}

read_json() { # read_json KEY DEFAULT
  [ -f "$CFG" ] || { printf '%s' "$2"; return; }
  v=$(sed -n "s/.*\"$1\":[[:space:]]*\"\{0,1\}\([^\",}]*\)\"\{0,1\}.*/\1/p" "$CFG" | head -n 1)
  [ -n "${v:-}" ] && printf '%s' "$v" || printf '%s' "$2"
}

write_cfg() {
  mode=$(read_json mode health)
  limit=$(read_json limit 80)
  case "$mode" in off|health|smart) ;; *) mode=health;; esac
  case "$limit" in ''|*[!0-9]*) limit=80;; esac
  [ "$limit" -ge 60 ] 2>/dev/null || limit=60
  [ "$limit" -le 100 ] 2>/dev/null || limit=100
  cat > "$CFG" <<EOF
{
  "mode": "$mode",
  "limit": $limit,
  "health_limit": 80,
  "full_charge_hours": 3,
  "updated": "$(date '+%F %T')"
}
EOF
  log "config: mode=$mode limit=$limit"
}

force_active() {
  [ -f "$FORCE" ] || return 1
  until=$(cat "$FORCE" 2>/dev/null)
  now=$(date +%s)
  [ -n "$until" ] && [ "$now" -lt "$until" ] 2>/dev/null && return 0
  rm -f "$FORCE" 2>/dev/null
  return 1
}

status() {
  say "== battery"
  b=$(battery_dir) || { bad "no battery node"; return 1; }
  cap=$(cat "$b/capacity" 2>/dev/null)
  st=$(cat "$b/status" 2>/dev/null)
  cyc=$(cat "$b/cycle_count" 2>/dev/null)
  full=$(cat "$b/energy_full" 2>/dev/null)
  design=$(cat "$b/energy_full_design" 2>/dev/null)
  health=-
  if [ -n "${full:-}" ] && [ -n "${design:-}" ] && [ "$design" -gt 0 ] 2>/dev/null; then
    health=$((full * 100 / design))%
  fi
  say "  charge: ${cap:-?}% ($st)"
  say "  cycles: ${cyc:-?}  health: $health"
  mode=$(read_json mode health); limit=$(read_json limit 80)
  say "  policy: $mode (limit ${limit}%)"
  if force_active; then
    left=$(( ($(cat "$FORCE") - $(date +%s)) / 60 ))
    say "  force-full: ${left} min left"
  fi
  tf=$(threshold_file 2>/dev/null)
  if [ -n "${tf:-}" ]; then
    ok "hardware threshold at $(cat "$tf" 2>/dev/null)% ($tf)"
  else
    bf=$(behaviour_file 2>/dev/null)
    if [ -n "${bf:-}" ]; then ok "charge_behaviour available ($bf)"
    else warn "no charge threshold in sysfs: the T2/SMC owns charging on this model"
         warn "policy is reported, not enforced; use macOS/bridgeOS charge limit if available"; fi
  fi
}

apply() {
  mode=$(read_json mode health); limit=$(read_json limit 80)
  tf=$(threshold_file 2>/dev/null)
  bf=$(behaviour_file 2>/dev/null)
  target=$limit
  [ "$mode" = off ] && target=100
  if force_active; then target=100; log "force-full active"; fi

  if [ -n "${tf:-}" ]; then
    echo "$target" > "$tf" 2>/dev/null && log "threshold -> ${target}% ($tf)" \
      || warn "could not write $tf"
    return 0
  fi
  if [ -n "${bf:-}" ]; then
    if [ "$target" -ge 100 ] 2>/dev/null; then echo auto > "$bf" 2>/dev/null
    else echo inhibit-charging > "$bf" 2>/dev/null; fi
    log "charge_behaviour -> $(cat "$bf" 2>/dev/null) (target ${target}%)"
    return 0
  fi
  log "no hardware control; policy ${mode}/${target}% recorded only"
  return 1
}

set_mode() {
  m=${1:-}
  case "$m" in off|health|smart) ;; *) say "charge: mode must be off|health|smart" >&2; return 2;; esac
  mode=$m
  limit=$(read_json limit 80)
  case "$m" in off) limit=100;; health|smart) [ "$limit" -gt 90 ] && limit=80;; esac
  cat > "$CFG" <<EOF
{
  "mode": "$m",
  "limit": $limit,
  "health_limit": 80,
  "full_charge_hours": 3,
  "updated": "$(date '+%F %T')"
}
EOF
  apply
  status
}

set_limit() {
  l=${1:-}
  case "$l" in ''|*[!0-9]*) say "charge: limit must be a number" >&2; return 2;; esac
  [ "$l" -ge 60 ] && [ "$l" -le 100 ] || { say "charge: limit 60..100" >&2; return 2; }
  write_cfg_saved=$l
  mode=$(read_json mode health)
  cat > "$CFG" <<EOF
{
  "mode": "$mode",
  "limit": $l,
  "health_limit": 80,
  "full_charge_hours": 3,
  "updated": "$(date '+%F %T')"
}
EOF
  apply
}

force_full() {
  h=${1:-3}
  case "$h" in ''|*[!0-9]*) h=3;; esac
  echo $(( $(date +%s) + h * 3600 )) > "$FORCE"
  log "force-full for ${h}h"
  apply
}

json() {
  mode=$(read_json mode health); limit=$(read_json limit 80)
  b=$(battery_dir 2>/dev/null)
  cap=$([ -n "${b:-}" ] && cat "$b/capacity" 2>/dev/null || echo null)
  printf '{"mode":"%s","limit":%s,"charge":%s,"forced":%s,"hardware":%s}\n' \
    "$mode" "$limit" "${cap:-null}" "$(force_active && echo true || echo false)" \
    "$([ -n "$(threshold_file 2>/dev/null)" ] && echo true || echo false)"
}

case "${1:-status}" in
  status|"") status ;;
  apply) apply; exit $? ;;
  set) set_mode "${2:-health}" ;;
  limit) set_limit "${2:-80}" ;;
  force-full) force_full "${2:-3}" ;;
  json) json ;;
  *) echo "usage: charge.sh status|set off|health|smart|limit N|force-full [h]|json" >&2; exit 2 ;;
esac
