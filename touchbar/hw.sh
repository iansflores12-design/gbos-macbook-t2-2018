#!/system/bin/sh
# gbOS86 — Touch Bar física (panel T2, USB 05ac:8302).
#
# El overlay de Android se dibuja en la pantalla principal. El panel de verdad
# lo pinta el T2 cuando hid_appletb_kbd está enlazado y mode=2 (teclas de
# brillo/volumen/medios, como Boot Camp). Fn cambia a F1–F12.
#
#   0 = solo Esc   1 = F1–F12   2 = medios/brillo   3 = apagada
#
# uso: hw.sh [número de arranque]
# log: logs/boot-N/touchbar-hw.txt  (o stdout si no hay N)
N=${1:-}
G=${G:-/postinstall/gbos}
[ -d "$G" ] || G=/gbos/gbos
SYS=${GBOS_SYS:-/sys}
LOG=
if [ -n "$N" ] && [ -d "$G/logs" ]; then
  mkdir -p "$G/logs/boot-$N" 2>/dev/null
  LOG=$G/logs/boot-$N/touchbar-hw.txt
  exec >>"$LOG" 2>&1
fi
echo "== touchbar-hw $(date) boot=${N:-?}"

say() { echo "tb-hw: $*"; }

has_usb() {
  for d in "$SYS"/bus/usb/devices/*/idProduct; do
    [ -f "$d" ] || continue
    case "$(cat "$d" 2>/dev/null)" in 8302|8102) return 0 ;; esac
  done
  return 1
}

load_mods() {
  modprobe -q hid_appletb_bl 2>/dev/null
  modprobe -q sparse-keymap 2>/dev/null
  modprobe -q hid_appletb_kbd 2>/dev/null
}

set_mode() {
  n=0
  for f in "$SYS"/bus/hid/devices/*/mode; do
    [ -f "$f" ] || continue
    case "$(readlink "${f%/mode}/driver" 2>/dev/null)" in
      *appletb*kbd*) ;;
      *) continue ;;
    esac
    echo "${TOUCHBAR_MODE:-2}" > "$f" 2>/dev/null && n=$((n + 1)) \
      && say "mode $(cat "$f" 2>/dev/null) -> $f"
  done
  [ "$n" -gt 0 ]
}

set_bl() {
  n=0
  for b in "$SYS"/class/backlight/appletb_backlight/brightness; do
    [ -w "$b" ] || continue
    max=$(cat "${b%brightness}max_brightness" 2>/dev/null)
    echo "${max:-2}" > "$b" 2>/dev/null && n=$((n + 1)) \
      && say "backlight $(cat "$b") / ${max:-2}"
  done
  [ "$n" -gt 0 ]
}

load_mods
i=0
while [ "$i" -lt 30 ]; do
  has_usb && break
  sleep 1
  i=$((i + 1))
  [ $((i % 5)) -eq 0 ] && load_mods
done

if ! has_usb; then
  say "USB 05ac:8302/8102 no enumeró (bce-vhci). El T2 no mostró el panel este arranque."
  say "módulos: $(grep -E 'hid_appletb|apple_bce' /proc/modules 2>/dev/null | awk '{print $1}' | tr '\n' ' ')"
  exit 1
fi

load_mods
mdev -s 2>/dev/null
sleep 0.3 2>/dev/null || true

# The 8302 keyboard HID can probe before USB 8102 creates appletb_backlight, then log
# "Failed to get backlight device". Rebind that one HID device after the backlight exists.
rebind_kbd_after_backlight() {
  [ -e "$SYS/class/backlight/appletb_backlight/brightness" ] || return 0
  for f in "$SYS"/bus/hid/devices/*/mode; do
    [ -f "$f" ] || continue
    d=${f%/mode}; id=${d##*/}; drv=$(readlink -f "$d/driver" 2>/dev/null)
    case "$drv" in *hid-appletb-kbd*)
      [ -w "$drv/unbind" ] && [ -w "$drv/bind" ] || continue
      if echo "$id" > "$drv/unbind" 2>/dev/null; then
        sleep 0.2
        echo "$id" > "$drv/bind" 2>/dev/null && say "rebound $id after appletb_backlight appeared"
      fi
      ;;
    esac
  done
}
rebind_kbd_after_backlight
sleep 0.2 2>/dev/null || true

if set_mode; then
  say "hid-appletb-kbd listo (Fn = F1–F12, suelta = medios)"
else
  say "el USB está, pero aún no hay sysfs mode (¿hid_appletb_kbd? $(lsmod 2>/dev/null | grep appletb))"
fi
set_bl || say "sin appletb_backlight (hid_appletb_bl)"
grep -E 'hid_appletb|apple_bce' /proc/modules 2>/dev/null
exit 0
