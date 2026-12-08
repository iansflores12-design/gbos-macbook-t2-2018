#!/system/bin/sh
# gbOS86 — arranque de la Touch Bar.
#
# Por defecto: panel físico T2 (hid_appletb_kbd). El overlay de Android se
# dibuja en la pantalla principal, no en la barra, y dumpsys window cada 3 s
# + WebView encima de todas las apps traban el sistema. Solo se abre si
# TOUCHBAR_OVERLAY=1 en gbos.cfg.
#
#   TOUCHBAR=0           apaga todo
#   TOUCHBAR_OVERLAY=1   overlay en la pantalla (demo / PCs sin T2)
#   TOUCHBAR_MODE=2      0=Esc 1=F1–12 2=medios (default)
#
# uso: tb-run.sh <número de arranque>
N=$1
G=/postinstall/gbos
LOG=$G/logs/boot-$N/touchbar.txt
PKG=org.gbos.touchbar
cfgv() { sed -n "s/^$1=//p" "$G/gbos.cfg" 2>/dev/null | tail -n 1 | tr -d '\r'; }
TOUCHBAR=${TOUCHBAR:-$(cfgv TOUCHBAR)}; TOUCHBAR=${TOUCHBAR:-1}
TOUCHBAR_OVERLAY=${TOUCHBAR_OVERLAY:-$(cfgv TOUCHBAR_OVERLAY)}; TOUCHBAR_OVERLAY=${TOUCHBAR_OVERLAY:-0}
TOUCHBAR_MODE=${TOUCHBAR_MODE:-$(cfgv TOUCHBAR_MODE)}; TOUCHBAR_MODE=${TOUCHBAR_MODE:-2}
TOUCHBAR_EVERY=${TOUCHBAR_EVERY:-$(cfgv TOUCHBAR_EVERY)}; TOUCHBAR_EVERY=${TOUCHBAR_EVERY:-3}
export TOUCHBAR TOUCHBAR_OVERLAY TOUCHBAR_MODE TOUCHBAR_EVERY

exec >>"$LOG" 2>&1
echo "== touchbar $(date) (boot $N)"
echo "settings: touchbar=$TOUCHBAR overlay=$TOUCHBAR_OVERLAY mode=$TOUCHBAR_MODE every=$TOUCHBAR_EVERY"

if [ "${TOUCHBAR:-1}" = 0 ]; then
  echo "TOUCHBAR=0: nada que abrir"
  exit 0
fi

sh $G/touchbar/hw.sh "$N"
hw=$?
echo "hw.sh exit=$hw"

if [ "${TOUCHBAR_OVERLAY:-0}" != 1 ]; then
  echo "overlay off: la barra es el panel T2 (TOUCHBAR_OVERLAY=1 para la tira en pantalla)"
  exit 0
fi

# APK installs default to Android's headless user 0; the desktop is user 10.
# Make the same package available to the interactive user before starting its overlay service.
pm install-existing --user 10 "$PKG" >> "$LOG" 2>&1 || true
i=0
while [ $i -lt 60 ]; do
  pm path --user 10 "$PKG" >/dev/null 2>&1 && break
  sleep 2
  i=$((i + 1))
done
if ! pm path --user 10 "$PKG" >/dev/null 2>&1; then
  echo "no está $PKG para user 10: pm path --user 10 falló"
  exit 0
fi

appops set --user 10 "$PKG" SYSTEM_ALERT_WINDOW allow && echo "appops user 10 SYSTEM_ALERT_WINDOW: allow" \
  || echo "appops user 10 SYSTEM_ALERT_WINDOW: FALLÓ (la barra no podrá dibujarse)"

start gbos_tbexec 2>/dev/null || true
exec sh $G/touchbar/touchbar.sh --watch "${TOUCHBAR_EVERY:-3}" 2>/dev/null
