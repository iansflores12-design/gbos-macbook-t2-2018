#!/system/bin/sh
set -eu
D=/data/gbos-linux/.gemini
mkdir -p "$D"
[ -f "$D/config.json" ] || cp /postinstall/gbos/tools/gemini/config.example.json "$D/config.json"
chmod 600 "$D/config.json"
printf 'Gemini config: %s\n' "$D/config.json"
