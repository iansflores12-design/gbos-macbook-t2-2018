#!/system/bin/sh
# gbOS86 — Android <-> Linux shared files (read-only check)
# ---------------------------------------------------------------------------
# linuxd itself shares user 10's Download, Documents, Pictures, Music, Movies
# and Videos folders into /home/user of the container, inside the container's
# own mount namespace. This script mounts nothing; it only reports whether
# those mounts are there.
#
#   bridge.sh check [--wait]   list the shared folders seen by the container
#   bridge.sh json             state for the Toolbox
# (apply and repair are accepted and mean check.) Requires root.
# ---------------------------------------------------------------------------
set -u

PIDFILE=${GBOS_LINUX_PIDFILE:-/data/gbos-linux/run/init.pid}
PROC=${GBOS_PROC:-/proc}
LOG=${GBOS_BRIDGE_LOG:-}

say() { printf '%s\n' "$*"; [ -z "$LOG" ] || printf '%s %s\n' "$(date '+%H:%M:%S')" "$*" >> "$LOG" 2>/dev/null; }

mounts_file() {
  _p=$(cat "$PIDFILE" 2>/dev/null)
  [ -n "${_p:-}" ] && [ -r "$PROC/$_p/mounts" ] && printf '%s' "$PROC/$_p/mounts"
}

# Names under /home/user that are FUSE mounts (Android shared storage).
shared() {
  _m=$(mounts_file) || return 1
  [ -n "$_m" ] || return 1
  awk '$2 ~ "^/home/user/[^/]+$" && $3 ~ /fuse|sdcardfs/ { sub("^/home/user/", "", $2); print $2 }' "$_m" | sort -u
}

check() {
  if [ "${1:-}" = --wait ]; then # the container starts when the user opens it
    _n=0
    while [ -z "$(mounts_file)" ] && [ "$_n" -lt "${GBOS_WAIT_TRIES:-360}" ]; do
      _n=$((_n + 1)); sleep "${GBOS_WAIT_SLEEP:-10}"
    done
    sleep "${GBOS_WAIT_SLEEP:-10}" # let linuxd attach the folders
  fi
  [ -n "$(mounts_file)" ] || { say "[warn] container not running; cannot check shared folders"; return 1; }
  _l=$(shared)
  [ -n "$_l" ] || { say "[fail] no Android folder is mounted in /home/user"; return 1; }
  for d in $_l; do say "[ok] /home/user/$d is shared with Android"; done
}

case "${1:-check}" in
  check|apply|repair) check "${2:-}" ;;
  json)
    _l=$(shared 2>/dev/null | tr '\n' ' '); _l=${_l% }
    if [ -n "$_l" ]; then printf '{"android":"%s","linux":"/home/user: %s","mounted":true}\n' "$_l" "$_l"
    else printf '{"android":"","linux":"","mounted":false}\n'; fi ;;
  *) echo "usage: bridge.sh check [--wait]|json" >&2; exit 2 ;;
esac
