#!/system/bin/sh
# gbOS86 — Face ID bridge (Android side)
# ---------------------------------------------------------------------------
# Runs faceid.py inside the Linux container (where the camera and Python live)
# and exposes the three operations the lockscreen and Settings need:
#
#   face.sh status                 enrolled? camera? engine ready?
#   face.sh enroll [label]         capture + store a template
#   face.sh verify                 one unlock attempt; 0 = accept
#   face.sh clear
#
# The embedding never leaves the container. The Android UI only gets
# {"ok":true|false,...}. PIN/password remains the fallback on every path.
# ---------------------------------------------------------------------------
set -u

G=${GBOS_G:-/postinstall/gbos}
BASE=${GBOS_LINUX_BASE:-/data/gbos-linux}
LINUXD=$G/linux/linuxd
STATE=${GBOS_STATE:-/data/local/tmp}
LOG=${GBOS_FACE_LOG:-$STATE/gbos-face.log}
mkdir -p "$STATE" 2>/dev/null
say() { printf '%s\n' "$*"; }

# Run inside the container. HOME there is /home/user.
in_linux() {
  if [ -x "$LINUXD" ] && [ -d "$BASE/rootfs" ]; then
    "$LINUXD" run -- /usr/bin/python3 /usr/local/lib/gbos/faceid.py "$@" 2>>"$LOG"
  else
    say '{"ok":false,"error":"Linux Toolbox no está instalado"}'
    return 1
  fi
}

case "${1:-status}" in
  status)
    if [ -x "$LINUXD" ] && [ -d "$BASE/rootfs" ]; then
      in_linux list | tail -n 1
      say '{"camera":"'"$([ -e /dev/video0 ] && echo ready || echo missing)"'"}'
    else
      say '{"engine":"unavailable","reason":"linux-container"}'
    fi
    ;;
  enroll)
    shift || true
    in_linux enroll ${1:+--label "$1"}
    ;;
  verify)
    in_linux verify
    ;;
  clear)
    in_linux clear
    ;;
  selftest)
    in_linux selftest
    ;;
  *)
    echo "usage: face.sh status|enroll [label]|verify|clear|selftest" >&2
    exit 2
    ;;
esac
