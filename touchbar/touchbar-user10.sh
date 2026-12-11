#!/system/bin/sh
# Arranca la barra del usuario 10. Am start-service falla desde un uid en
# segundo plano ("app is in background uid null"); una Activity exportada sí
# puede, y ella arranca el servicio en primer plano.
set -u
G=/postinstall/gbos
N=${1:-0}
LOG=$G/logs/boot-$N/touchbar-user10.txt
PKG=org.gbos.touchbar
URI="file:///postinstall/gbos/touchbar/index.html?app=desktop&seed=%237C4DFF&theme=dark"
mkdir -p "$(dirname "$LOG")"
exec >>"$LOG" 2>&1
echo "== touchbar user10 $(date)"
# Display state for the "smaller screen" report: logical size and density, not
# just the DRM mode.
wm size; wm density
for k in display_size_forced display_density_forced; do echo "$k=$(settings get global $k 2>/dev/null)"; done
# The APK is an overlay on the MAIN display (it covers the bottom of the Retina
# panel), not on the T2 strip: only start it when gbos.cfg asks for it.
cfgv() { sed -n "s/^$1=//p" "$G/gbos.cfg" 2>/dev/null | tail -n 1 | tr -d '\r'; }
if [ "$(cfgv TOUCHBAR)" = 0 ] || [ "$(cfgv TOUCHBAR_OVERLAY)" != 1 ]; then
  am force-stop --user 10 "$PKG" >/dev/null 2>&1
  echo "overlay off (TOUCHBAR_OVERLAY!=1): la pantalla principal queda libre"
  exit 0
fi
for i in $(seq 1 60 2>/dev/null || awk 'BEGIN{for(i=1;i<=60;i++)print i}'); do
  pm path --user 10 "$PKG" >/dev/null 2>&1 && break
  sleep 2
done
pm install-existing --user 10 "$PKG" >/dev/null 2>&1 || true
appops set --user 10 "$PKG" SYSTEM_ALERT_WINDOW allow >/dev/null 2>&1 || true
for i in $(seq 1 15 2>/dev/null || awk 'BEGIN{for(i=1;i<=15;i++)print i}'); do
  out=$(am start --user 10 -n "$PKG/.TouchBarActivity" -d "$URI" 2>&1); rc=$?
  echo "am start rc=$rc: $out"
  if [ $rc = 0 ]; then
    sleep 2
    if dumpsys activity services "$PKG" 2>/dev/null | grep -q 'TouchBarService'; then
      echo "TouchBarService started for user 10"; exit 0
    fi
  fi
  sleep 2
done
echo "TouchBarService could not be started for user 10"
exit 1
