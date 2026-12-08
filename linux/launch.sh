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
exec "$G/linux/linuxd" serve
