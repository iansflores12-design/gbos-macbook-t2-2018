#!/system/bin/sh
set -u
G=/postinstall/gbos
N=${1:-0}
LOG=$G/logs/boot-$N/touchbar-user10.txt
PKG=org.gbos.touchbar
mkdir -p "$(dirname "$LOG")"
exec >>"$LOG" 2>&1
echo "== touchbar user10 $(date)"
for i in $(seq 1 60 2>/dev/null || awk 'BEGIN{for(i=1;i<=60;i++)print i}'); do
  pm path --user 10 "$PKG" >/dev/null 2>&1 && break
  sleep 2
done
pm install-existing --user 10 "$PKG" >/dev/null 2>&1 || true
appops set --user 10 "$PKG" SYSTEM_ALERT_WINDOW allow >/dev/null 2>&1 || true
for i in $(seq 1 15 2>/dev/null || awk 'BEGIN{for(i=1;i<=15;i++)print i}'); do
  am start-service --user 10 -n "$PKG/.TouchBarService" -d "file:///postinstall/gbos/touchbar/index.html?app=desktop&seed=%237C4DFF&theme=dark" >/dev/null 2>&1 && {
    echo "TouchBarService started for user 10"; exit 0;
  }
  sleep 2
done
echo "TouchBarService could not be started for user 10"
exit 1
