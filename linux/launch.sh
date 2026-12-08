#!/system/bin/sh
# Ensure the bundled rootfs exists before opening the Linux host socket.
# First boot can take several minutes; subsequent starts skip extraction.
set -u
G=${GBOS_G:-/postinstall/gbos}
BASE=/data/gbos-linux
ROOT=$BASE/rootfs
TAR=$G/linux/debian13-gbos.tar.gz
LOG=$BASE/log/container.log
mkdir -p "$BASE/log" "$BASE/run"
if [ ! -x "$ROOT/usr/bin/sh" ] && [ ! -x "$ROOT/bin/sh" ] && [ ! -L "$ROOT/bin" ]; then
  if [ ! -f "$TAR" ]; then
    echo "linux-launch: rootfs missing and bundle absent: $TAR" >> "$LOG"
  else
    echo "linux-launch: installing bundled Debian rootfs (first start may take minutes)" >> "$LOG"
    "$G/linux/linuxd" install-rootfs "$TAR" >> "$LOG" 2>&1 || echo "linux-launch: rootfs installation failed" >> "$LOG"
  fi
fi
# Apply the small local overlay on every start so later icon/font/Gemini fixes reach an existing rootfs too.
if [ -d "$G/linux/share/rootfs" ]; then
  mkdir -p "$ROOT"
  cp -a "$G/linux/share/rootfs/." "$ROOT/" 2>> "$LOG" || echo "linux-launch: rootfs overlay copy failed" >> "$LOG"
fi
# FAT has no Unix executable bits; set the small Toolbox commands after overlay/rootfs setup.
for f in gbos-gemini gbos-gemini-set-key gbos-gemini-setup gbos-app-icon gbos-app-manager; do
  [ ! -f "$ROOT/usr/local/bin/$f" ] || chmod 0755 "$ROOT/usr/local/bin/$f" 2>/dev/null || true
done
# The host app prepares its install/save dirs (mkdirs under /data/gbos-linux/home/.cache) as a normal app
# user before it can open files. That user cannot create /data/gbos-linux/home itself, so without this
# step the app shows "El entorno de aplicaciones todavía no está listo (no hay carpeta de usuario)".
# Create the home as root and hand it to the host app's uid; seed it from the rootfs skeleton only when
# it is still empty, so a user's files are never overwritten.
HOME_DIR=$BASE/home
HOST_UID=$(awk '$1=="os.gbos.linuxhost"{print $2}' /data/system/packages.list 2>/dev/null | head -n 1)
[ -n "${HOST_UID:-}" ] || HOST_UID=10100
mkdir -p "$HOME_DIR/.cache/gbos-install" 2>/dev/null
if [ -d "$ROOT/home/user" ]; then
  rest=$(ls -A "$HOME_DIR" 2>/dev/null | grep -vFx '.cache' | head -n 1)
  if [ -z "${rest:-}" ]; then
    cp -a "$ROOT/home/user/." "$HOME_DIR/" 2>>"$LOG" || echo "linux-launch: home seed failed" >> "$LOG"
    mkdir -p "$HOME_DIR/.cache/gbos-install" 2>/dev/null
  fi
fi
HOME_UID=$(ls -ldn "$HOME_DIR" 2>/dev/null | awk '{print $3}')
if [ "${HOME_UID:-}" != "$HOST_UID" ]; then
  chown -R "$HOST_UID:$HOST_UID" "$HOME_DIR" 2>>"$LOG" || echo "linux-launch: could not chown $HOME_DIR to uid $HOST_UID" >> "$LOG"
fi
# Cheap repair if an earlier boot left these root-owned; the rest of the tree is already correct.
chown "$HOST_UID:$HOST_UID" "$HOME_DIR" "$HOME_DIR/.cache" "$HOME_DIR/.cache/gbos-install" 2>/dev/null || true
chmod 0700 "$HOME_DIR" 2>/dev/null || true
echo "linux-launch: home $HOME_DIR ready for uid $HOST_UID" >> "$LOG"
exec "$G/linux/linuxd" serve
