#!/bin/sh
set -eu
SRC=${1:-/Volumes/GBOSSYS/gbos}
OUT=${2:-$HOME/Desktop/GBOS-INSTALLER-USB}
rm -rf "$OUT"
mkdir -p "$OUT/gbos"
cp -a "$SRC"/. "$OUT/gbos"/
rm -rf "$OUT/gbos/.git" "$OUT/gbos/logs" "$OUT/gbos/.repair-backup-"*
printf 'USB payload staged at %s\n' "$OUT"
