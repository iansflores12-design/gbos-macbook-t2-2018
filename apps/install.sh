#!/system/bin/sh
# Extra apps from the stick: every gbos/apps/*.apk is installed at boot_completed (service gbos_apps in hook.sh), first for a
# macOS-style dock (e.g. Smart Dock, open source, github.com/axel358/smartdock), but any APK works. Nothing is downloaded here:
# put the APKs in usb/apps/ before building, or in gbos/apps/ on the stick.
#
#   install.sh N [HOME]   N = boot number (log goes to gbos/logs/boot-N/apps.txt)
#                         HOME = package/activity to make the default home app (gbos.cfg DOCK_HOME), empty = leave Google's
#
# An APK is installed again only when its file changed (sha256 kept in /data/local/gbos-apps/), so a persistent install or a looper
# stick does not reinstall on every boot; a live boot (tmpfs /data) installs them each time. Removing an APK from the stick does
# not uninstall the app.
G=/postinstall/gbos
N=$1
HOME_ACT=$2
LOG=$G/logs/boot-$N/apps.txt
ST=/data/local/gbos-apps
mkdir -p "$(dirname "$LOG")" "$ST" /data/local/tmp
: > "$LOG"
say() { echo "$*" >> "$LOG"; echo "apps: $*"; }

n=0
for apk in $G/apps/*.apk; do
  [ -f "$apk" ] || continue
  n=$((n+1))
  name=${apk##*/}
  sum=$(sha256sum "$apk" 2>/dev/null | cut -d' ' -f1)
  if [ -n "$sum" ] && [ "$(cat "$ST/$name.sha" 2>/dev/null)" = "$sum" ]; then
    say "$name: already installed (unchanged)"
    continue
  fi
  cp "$apk" /data/local/tmp/gbos-app.apk
  out=$(pm install -r -g /data/local/tmp/gbos-app.apk 2>&1)
  case "$out" in
    *INSTALL_FAILED_UPDATE_INCOMPATIBLE*)
      # PackageManager cannot update across signing keys. Reinstall only these gbOS-owned host shells;
      # the Linux rootfs/config live separately under /data/gbos-linux and remain untouched.
      pkg=
      case "$name" in
        gbos-touchbar.apk) pkg=org.gbos.touchbar ;;
        gbos-toolbox.apk) pkg=org.gbos.toolbox ;;
        gbos-linuxhost.apk) pkg=os.gbos.linuxhost ;;
      esac
      if [ -n "$pkg" ] && pm uninstall "$pkg" >/dev/null 2>&1; then
        out=$(pm install -r -g /data/local/tmp/gbos-app.apk 2>&1)
      fi
      ;;
  esac
  rm -f /data/local/tmp/gbos-app.apk
  say "$name: pm install: $out"
  case "$out" in *Success*) echo "$sum" > "$ST/$name.sha";; esac
done
[ $n = 0 ] && say "no APKs in gbos/apps/"

# Linux host home: on first boot linux/launch.sh runs before this script installs os.gbos.linuxhost, so it
# cannot know the app's uid. Fix ownership here (after pm install) so AppImage/.deb installs work on the
# very first boot instead of showing "no hay carpeta de usuario" until the next one.
host_uid=$(awk '$1=="os.gbos.linuxhost"{print $2}' /data/system/packages.list 2>/dev/null | head -n 1)
home=/data/gbos-linux/home
if [ -n "${host_uid:-}" ] && [ -d "$home" ]; then
  home_uid=$(ls -ldn "$home" 2>/dev/null | awk '{print $3}')
  [ "$home_uid" = "$host_uid" ] || chown -R "$host_uid:$host_uid" "$home" 2>/dev/null
  mkdir -p "$home/.cache/gbos-install" 2>/dev/null
  chown "$host_uid:$host_uid" "$home" "$home/.cache" "$home/.cache/gbos-install" 2>/dev/null
  say "linux home: $home owned by os.gbos.linuxhost uid $host_uid"
fi

# DOCK_HOME="package/.Activity": the dock as the default home app (Google's launcher stays installed; clearing DOCK_HOME and
# choosing it again in Settings > Apps > Default apps brings it back).
if [ -n "$HOME_ACT" ]; then
  out=$(cmd package set-home-activity "$HOME_ACT" 2>&1)
  say "home app $HOME_ACT: ${out:-ok}"
fi
