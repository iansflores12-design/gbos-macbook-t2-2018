#!/system/bin/sh
# gbOS86 — suspend / resume repair
# ---------------------------------------------------------------------------
# The T2 holds the keyboard, trackpad, Touch Bar, audio and camera. A naive
# suspend leaves one of them armed as a wakeup source, or resumes without
# re-arming the input seat, which is the reported hang / lost-session state.
#
#   suspend.sh check     verify the sleep path, wakeup sources and hooks
#   suspend.sh prepare   run before sleep (saves state, gates T2 devices)
#   suspend.sh resume    run after wake (re-arms input, backlight, Touch Bar)
#   suspend.sh arm       install prepare/resume hooks (systemd or init)
#   suspend.sh test      suspend once, only with GBOS_SUSPEND_TEST=1
#
# prepare/resume are idempotent and safe to run by hand.
# ---------------------------------------------------------------------------
set -u

SYS=${GBOS_SYS:-/sys}
G=${GBOS_G:-/postinstall/gbos}
STATE=${GBOS_STATE:-/data/local/tmp}
LOG=${GBOS_SUSPEND_LOG:-$STATE/gbos-suspend.log}
SAVED=$STATE/gbos-backlight.saved
mkdir -p "$STATE" 2>/dev/null
say() { printf '%s\n' "$*"; }
log() { say "$*"; say "$(date '+%H:%M:%S') $*" >> "$LOG" 2>/dev/null; }
ok() { say "  [ok]   $*"; }
warn() { say "  [warn] $*"; }
bad() { say "  [fail] $*"; }

check() {
  say "== suspend"
  if [ -f "$SYS/power/state" ]; then
    say "  states: $(cat "$SYS/power/state" 2>/dev/null | tr '\n' ' ')"
  else
    warn "no $SYS/power/state (fake sysfs?)"
  fi
  if [ -f "$SYS/power/mem_sleep" ]; then
    say "  mem_sleep: $(cat "$SYS/power/mem_sleep" 2>/dev/null)"
    case "$(cat "$SYS/power/mem_sleep" 2>/dev/null)" in
      *'[s2idle]'*) ok "s2idle selected (the only safe mode on T2)";;
      *) warn "s2idle not selected: T2 suspend-to-RAM is unreliable";;
    esac
  fi
  say "-- wakeup sources (enabled ones only)"
  n=0
  for w in "$SYS"/class/wakeup/wakeup*; do
    [ -e "$w" ] || continue
    [ "$(cat "$w/status" 2>/dev/null)" = enabled ] || continue
    n=$((n+1))
    [ "$n" -le 25 ] && say "  ${w##*/}: $(cat "$w/name" 2>/dev/null)"
  done
  say "  enabled: $n"
  # The T2 bridge and the internal keyboard must NOT be wakeup sources: the
  # lid (or the power button) should be the only one on this laptop.
  for w in "$SYS"/class/wakeup/wakeup*; do
    [ -e "$w" ] || continue
    nm=$(cat "$w/name" 2>/dev/null)
    case "$nm" in
      *T2*|*apple-bce*|*iBridge*)
        [ "$(cat "$w/status" 2>/dev/null)" = enabled ] && warn "T2 device is a wakeup source: $nm";;
    esac
  done
  say "-- hooks"
  for h in /lib/systemd/system-sleep/gbos-suspend /etc/gbos/suspend.hook; do
    [ -e "$h" ] && ok "$h" || warn "$h missing (run --arm)"
  done
  say "-- services"
  [ "$(getprop init.svc.gbos_tbwatchdog 2>/dev/null)" = running ] && ok "gbos_tbwatchdog running" || true
}

save_state() {
  b=$(for p in "$SYS"/class/backlight/*; do [ -e "$p" ] && echo "$p"; done)
  : > "$SAVED"
  for p in $b; do
    echo "$p $(cat "$p/brightness" 2>/dev/null)" >> "$SAVED"
  done
  for k in "$SYS"/class/leds/*kbd_backlight*; do
    [ -e "$k" ] || continue
    echo "$k $(cat "$k/brightness" 2>/dev/null)" >> "$SAVED"
  done
  log "saved $(wc -l < "$SAVED" 2>/dev/null) brightness entries"
}

prepare() {
  log "== suspend prepare"
  save_state
  # Keep the T2 bridge out of D3 while suspended; it does not survive the
  # transition reliably and takes audio/camera with it on resume.
  for f in "$SYS"/bus/pci/devices/*/power/control; do
    d=$(dirname "$f")
    [ "$(cat "$d/vendor" 2>/dev/null)" = 0x106b ] || continue
    echo on > "$f" 2>/dev/null && log "T2 $(basename "$d") power/control=on"
  done
  # Stop the Touch Bar renderer's mode changes during sleep; the watchdog
  # re-arms after resume.
  [ -x "$G/touchbar/watchdog.sh" ] && sh "$G/touchbar/watchdog.sh" --once >/dev/null 2>&1
  log "prepare done"
}

resume() {
  log "== suspend resume"
  sleep 1
  # Re-arm input: after s2idle the Apple SPI trackpad sometimes needs a
  # rescan before libinput sees it again.
  if command -v mdev >/dev/null 2>&1; then mdev -s 2>/dev/null; fi
  if command -v input >/dev/null 2>&1; then input keyevent 0 >/dev/null 2>&1; fi
  # Backlight restore (panel and keyboard), touchbar watchdog, GPU policy.
  [ -x "$G/touchbar/watchdog.sh" ] && sh "$G/touchbar/watchdog.sh" --resume >/dev/null 2>&1
  [ -x "$G/power/gpu-select.sh" ] && sh "$G/power/gpu-select.sh" status >/dev/null 2>&1
  [ -x "$G/power/charge.sh" ] && sh "$G/power/charge.sh" status >/dev/null 2>&1
  [ -x "$G/security/backlight.sh" ] && sh "$G/security/backlight.sh" --restore >/dev/null 2>&1
  # The lockscreen must be up after wake; do not touch it, only report.
  log "resume done"
}

arm() {
  hook=/lib/systemd/system-sleep/gbos-suspend
  if [ -d /lib/systemd/system-sleep ] || mkdir -p /lib/systemd/system-sleep 2>/dev/null; then
    cat > "$hook" <<EOF
#!/bin/sh
# installed by gbOS security/suspend.sh
case "\$1" in
  pre)  sh $G/security/suspend.sh prepare ;;
  post) sh $G/security/suspend.sh resume ;;
esac
EOF
    chmod 0755 "$hook" 2>/dev/null && log "installed $hook"
  else
    warn "cannot write $hook"
  fi
  # Android init path (gbOS uses init services, not systemd).
  mkdir -p /etc/gbos 2>/dev/null
  printf '#!/system/bin/sh\nsh %s/security/suspend.sh prepare\n' "$G" > /etc/gbos/suspend.hook 2>/dev/null
  chmod 0755 /etc/gbos/suspend.hook 2>/dev/null
  log "armed"
}

test_suspend() {
  if [ "${GBOS_SUSPEND_TEST:-0}" != 1 ]; then
    say "suspend: refusing to sleep without GBOS_SUSPEND_TEST=1 (would drop your session)"
    return 2
  fi
  prepare
  say "suspending now (echo mem > /sys/power/state)…"
  echo mem > "$SYS/power/state" 2>/dev/null || { bad "suspend failed"; return 1; }
  resume
}

case "${1:-check}" in
  check|"") check ;;
  prepare) prepare ;;
  resume) resume ;;
  arm) arm ;;
  test) test_suspend ;;
  *) echo "usage: suspend.sh check|prepare|resume|arm|test" >&2; exit 2 ;;
esac
