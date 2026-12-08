#!/system/bin/sh
# Guard against the Google Scene Viewer recursion found in crash.txt.
# It disables only the unsupported AR component and the crashed process; it does
# not disable normal Google Search or its Launcher integration.
CFG=/postinstall/gbos/gbos.cfg
PKG=com.google.android.googlequicksearchbox
ACT=$PKG/com.google.android.apps.search.sceneviewer.ViewerActivity
AR=com.google.ar.core
while :; do
  for u in 0 10; do
    pm disable --user "$u" "$ACT" >/dev/null 2>&1
    pm disable-user --user "$u" "$AR" >/dev/null 2>&1
  done
  ps -A -o NAME,PID 2>/dev/null | grep -q 'SceneViewer\|sceneviewer' && am force-stop --user 10 "$PKG" >/dev/null 2>&1
  sleep 5
done
