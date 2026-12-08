#!/system/bin/sh
# One-time block for Google's Scene Viewer recursion, then a low-frequency guard.
# Normal Google Search remains enabled.
PKG=com.google.android.googlequicksearchbox
ACT=$PKG/com.google.android.apps.search.sceneviewer.ViewerActivity
AR=com.google.ar.core
LOG=/postinstall/gbos/logs/boot-${1:-0}/google-guard.txt
for u in 0 10; do
  pm disable-user --user "$u" "$ACT" >> "$LOG" 2>&1 || true
  pm path "$AR" >/dev/null 2>&1 && pm disable-user --user "$u" "$AR" >> "$LOG" 2>&1 || true
  pm enable-user --user "$u" "$PKG" >/dev/null 2>&1 || true
  pm path "$AR" >/dev/null 2>&1 && am force-stop --user "$u" "$AR" >/dev/null 2>&1 || true
done
while :; do
  if ps -A -o NAME 2>/dev/null | grep -qi 'sceneviewer'; then
    echo "$(date +%H:%M:%S) Scene Viewer process detected; stopping Google App to prevent recursive crash" >> "$LOG"
    pm enable-user --user 10 "$PKG" >/dev/null 2>&1 || true
  fi
  sleep 30
done
