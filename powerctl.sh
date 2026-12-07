#!/system/bin/sh
# powerctl.sh steady|hybrid|status: switch the power mode at run time (powerd.sh reads the file on every poll; as root: adb shell su 0 ...).
# status prints the mode, the profile powerd last applied and the last lines of its log. It never touches brightness or backlight.
F=${POWERD_MODE_FILE:-/data/local/tmp/gbos-power-mode}
case "$1" in
  steady|hybrid) echo "$1" > "$F" && echo "power mode: $1 (applies within a few seconds)";;
  status|"") echo "mode file: $(cat "$F" 2>/dev/null || echo '(none: gbos.cfg POWER_MODE, default hybrid)')"
             ls -d /postinstall/gbos/logs/boot-*/ 2>/dev/null | sort -t- -k2 -n | tail -1 | while read d; do tail -6 "${d}powerd.txt" 2>/dev/null; done;;
  *) echo "usage: powerctl.sh steady|hybrid|status" >&2; exit 2;;
esac
