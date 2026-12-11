#!/bin/sh
# Off-device regression tests for touchbar/{isolation,watchdog,touchbar-user10}.sh
# touchbar.sh and linux/bridge.sh. Uses a fake sysfs and temp dirs; writes nothing else.
#   sh tools/test/touchbar-bridge.sh          (SH=dash to pick the shell under test)
G=$(cd "$(dirname "$0")/../.." && pwd)
SH=${SH:-sh}
T=$(mktemp -d "${TMPDIR:-/tmp}/gbos-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
fail=0
t() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

card() { # card SYS N DRIVER CONNECTOR MODE
  mkdir -p "$1/class/drm/card$2/device" "$1/class/drm/card$2/card$2-$4"
  echo "DRIVER=$3" > "$1/class/drm/card$2/device/uevent"
  echo connected > "$1/class/drm/card$2/card$2-$4/status"
  echo "$5" > "$1/class/drm/card$2/card$2-$4/modes"
}
iso() { GBOS_G=$G GBOS_SYS=$1 GBOS_STATE=$2 GBOS_CMD=true $SH "$G/touchbar/isolation.sh" "$3" >/dev/null 2>&1; }
wd() { GBOS_G=$G GBOS_SYS=$1 GBOS_STATE=$2 GBOS_CMD=true $SH "$G/touchbar/watchdog.sh" "$3"; }

card "$T/none" 1 i915 eDP-1 2880x1800
iso "$T/none" "$T/s1" apply; rc=$?
t "no strip connector is not an error" '[ $rc = 0 ] && grep -q "^status=absent" "$T/s1/gbos-touchbar.drm"'
t "no strip connector is not reported as isolated" 'grep -q "^isolated=0" "$T/s1/gbos-touchbar.drm"'

card "$T/sep" 1 i915 eDP-1 2880x1800; card "$T/sep" 2 appletbdrm USB-1 2170x60
iso "$T/sep" "$T/s2" apply; rc=$?
t "strip on its own card is isolated" '[ $rc = 0 ] && grep -q "^isolated=1" "$T/s2/gbos-touchbar.drm"'

card "$T/shared" 1 i915 eDP-1 2880x1800; card "$T/shared" 1 i915 TouchBar-1 2170x60
iso "$T/shared" "$T/s3" apply; rc=$?
t "strip sharing the primary card is a violation" '[ $rc = 2 ]'

wd "$T/sep" "$T/s4" --once >/dev/null 2>&1; rc=$?
t "watchdog --once healthy" '[ $rc = 0 ]'

mkdir -p "$T/s5"
GBOS_G=$G GBOS_SYS=$T/none GBOS_STATE=$T/s5 GBOS_CMD=true $SH "$G/touchbar/watchdog.sh" > "$T/wd.out" 2>&1 &
pid=$!; sleep 12
alive=0; kill -0 $pid 2>/dev/null && alive=1; kill $pid 2>/dev/null; wait $pid 2>/dev/null
t "watchdog loop survives panel.conf and stays quiet without a strip" '[ $alive = 1 ] && [ $(wc -l < "$T/wd.out") -le 2 ]'

# Overlay gate: with TOUCHBAR_OVERLAY=0 the APK must not be started.
mkdir -p "$T/g/touchbar" "$T/bin"
printf 'TOUCHBAR_OVERLAY=0\n' > "$T/g/gbos.cfg"
sed "s#^G=/postinstall/gbos#G=$T/g#" "$G/touchbar/touchbar-user10.sh" > "$T/g/touchbar/u10.sh"
for c in pm am appops dumpsys wm settings sleep; do printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\n' $c "$T" > "$T/bin/$c"; chmod +x "$T/bin/$c"; done
echo 'echo TouchBarService' >> "$T/bin/dumpsys"
PATH="$T/bin:$PATH" $SH "$T/g/touchbar/u10.sh" 1 >/dev/null 2>&1
t "overlay off: no 'am start'" '! grep -q "am start" "$T/calls"'
printf 'TOUCHBAR_OVERLAY=1\n' > "$T/g/gbos.cfg"; : > "$T/calls"
PATH="$T/bin:$PATH" $SH "$T/g/touchbar/u10.sh" 1 >/dev/null 2>&1
t "overlay on: 'am start' runs" 'grep -q "am start" "$T/calls"'

# touchbar.sh --run opens the bar too: same gate.
for v in 0 1; do
  printf 'TOUCHBAR_OVERLAY=%s\n' $v > "$T/g/gbos.cfg"; : > "$T/calls"
  PATH="$T/bin:$PATH" TOUCHBAR_DIR=$G/touchbar GBOS_CFG=$T/g/gbos.cfg $SH "$G/touchbar/touchbar.sh" --run >/dev/null 2>&1
  eval "n$v=\$(grep -c 'am start' \"$T/calls\")"
done
t "touchbar.sh --run opens nothing with the overlay off" '[ "$n0" = 0 ]'
t "touchbar.sh --run opens the bar with the overlay on" '[ "$n1" -ge 1 ]'

# Shared folders: report what the container's mount table shows.
mkdir -p "$T/proc/42"; echo 42 > "$T/init.pid"
printf '%s\n' '/dev/fuse /home/user/Downloads fuse rw 0 0' '/dev/x /home/user/.cache ext4 rw 0 0' > "$T/proc/42/mounts"
br() { GBOS_PROC=$T/proc GBOS_LINUX_PIDFILE=$T/init.pid $SH "$G/linux/bridge.sh" "$@"; }
t "bridge json lists only shared folders" '[ "$(br json)" = "{\"android\":\"Downloads\",\"linux\":\"/home/user: Downloads\",\"mounted\":true}" ]'
t "bridge check passes with a shared folder" 'br check >/dev/null'
: > "$T/proc/42/mounts"
t "bridge check fails without one" '! br check >/dev/null'

[ $fail = 0 ] && echo "all passed"
exit $fail
