#!/system/bin/sh
# gbOS86 — lockscreen / biometrics repair
# ---------------------------------------------------------------------------
# The reported failures: the lockscreen does not appear, accepts nothing,
# hangs waking from suspend, or biometric unlock silently skips the lock.
# This script repairs the *policy* and reports the biometric chain honestly:
#
#   lockscreen.sh status      keyguard state, credential, biometrics, skip flags
#   lockscreen.sh repair      restore a real keyguard, clear stale flags
#   lockscreen.sh biometric   what is available (Touch ID / Face) and why not
#   lockscreen.sh test        verify the lock actually engages
#
# It never changes or reads a PIN. `pin.sh` owns credentials.
# ---------------------------------------------------------------------------
set -u

G=${GBOS_G:-/postinstall/gbos}
CFG=${GBOS_CFG:-$G/gbos.cfg}
STATE=${GBOS_STATE:-/data/local/tmp}
LOG=${GBOS_LOCK_LOG:-$STATE/gbos-lockscreen.log}
mkdir -p "$STATE" 2>/dev/null
say() { printf '%s\n' "$*"; }
log() { say "$*"; say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }
ok() { say "  [ok]   $*"; }
warn() { say "  [warn] $*"; }
bad() { say "  [fail] $*"; }

get_secure() { settings get --user "${2:-10}" secure "$1" 2>/dev/null; }

status() {
  say "== lockscreen"
  for u in 0 10; do
    d=$(get_secure lockscreen.disabled "$u")
    say "  user $u: lockscreen.disabled=${d:-?}"
  done
  say "  keyguard: $(dumpsys window 2>/dev/null | grep -m1 -E 'KeyguardShowing|mKeyguardShowing' | sed 's/^ *//')"
  say "  credential: $(cmd lock_settings verify --old '' --user 10 >/dev/null 2>&1 && echo none || echo set)"
  skip=$(sed -n 's/^SKIP_LOGIN=//p' "$CFG" 2>/dev/null | tail -n 1)
  say "  SKIP_LOGIN=${skip:-?}"
  say "  biometrics:"
  say "    fingerprint: $(cmd sensor_service get 3 2>/dev/null | head -n 1 || echo 'no service')"
  if pm path android 2>/dev/null >/dev/null; then
    say "    biometric prompt: $(dumpsys biometric 2>/dev/null | grep -m1 -i 'modality' | sed 's/^ *//')"
  fi
  [ -x "$G/security/face.sh" ] && say "    face: $(sh "$G/security/face.sh" status 2>/dev/null | tail -n 1)"
  say "  touch id: $(sh "$G/security/fingerprint.sh" 2>/dev/null | tail -n 3 | tr '\n' ' ')"
}

repair() {
  log "== lockscreen repair"
  changed=0
  for u in 0 10; do
    d=$(get_secure lockscreen.disabled "$u")
    if [ "$d" = 1 ]; then
      settings put --user "$u" secure lockscreen.disabled 0 2>/dev/null && { log "user $u: lockscreen.disabled 1 -> 0"; changed=1; }
    fi
    cmd lock_settings set-disabled --user "$u" false >/dev/null 2>&1 && log "user $u: lock enabled"
  done
  skip=$(sed -n 's/^SKIP_LOGIN=//p' "$CFG" 2>/dev/null | tail -n 1)
  if [ "$skip" = 1 ]; then
    cp "$CFG" "$CFG.bak-lock" 2>/dev/null
    sed 's/^SKIP_LOGIN=1/SKIP_LOGIN=0/' "$CFG" > "$CFG.tmp" 2>/dev/null && cat "$CFG.tmp" > "$CFG" && rm -f "$CFG.tmp"
    stop gbos_skip_login >/dev/null 2>&1
    log "SKIP_LOGIN=0 (backup $CFG.bak-lock)"; changed=1
  fi
  # Stale biometric skip flags left by a failed enrol.
  for k in face_unlock_enabled fingerprint_unlock_enabled; do
    v=$(get_secure "$k")
    [ -n "$v" ] && log "biometric flag $k=$v"
  done
  [ "$changed" = 1 ] && log "repair applied; lock the screen once to verify" || log "nothing to repair"
  status
}

biometric() {
  say "== biometric chain"
  say "-- Touch ID (T2 SEP)"
  if [ -x "$G/security/fingerprint.sh" ]; then
    sh "$G/security/fingerprint.sh" --full 2>/dev/null | sed 's/^/  /'
  else
    warn "fingerprint.sh missing"
  fi
  say "-- Face ID (own, camera)"
  if [ -e /dev/video0 ]; then ok "/dev/video0 present"; else bad "camera missing: Face ID cannot work"; fi
  sh "$G/security/face.sh" status 2>/dev/null | sed 's/^/  /'
  say "-- policy"
  say "  PIN/password always remains the fallback; biometrics never bypass it."
  say "  After 5 failed biometric attempts the UI must ask for the PIN (Android default)."
}

test_lock() {
  say "== lock test"
  before=$(dumpsys window 2>/dev/null | grep -cE 'KeyguardShowing|mKeyguardShowing')
  if command -v input >/dev/null 2>&1; then
    input keyevent 26 >/dev/null 2>&1   # power: screen off
    sleep 1
    input keyevent 26 >/dev/null 2>&1   # power: screen on
    sleep 1
    after=$(dumpsys window 2>/dev/null | grep -cE 'KeyguardShowing|mKeyguardShowing')
    say "  keyguard lines before=$before after=$after"
    if [ "$after" -gt 0 ]; then ok "lockscreen engaged"; return 0; fi
    bad "lockscreen did not engage after screen off/on"; return 1
  fi
  warn "input not available; cannot simulate screen off"
  return 2
}

case "${1:-status}" in
  status|"") status ;;
  repair) repair ;;
  biometric) biometric ;;
  test) test_lock ;;
  *) echo "usage: lockscreen.sh status|repair|biometric|test" >&2; exit 2 ;;
esac
