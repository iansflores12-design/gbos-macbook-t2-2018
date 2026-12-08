#!/bin/sh
# Run inside Linux Toolbox to create the local Gemini configuration template.
set -eu
D=${XDG_CONFIG_HOME:-$HOME/.config}/gbos-gemini
mkdir -p "$D"
[ -f "$D/config.json" ] || cp /usr/local/share/gbos-gemini/config.example.json "$D/config.json"
chmod 600 "$D/config.json"
printf 'Gemini config: %s/config.json\n' "$D"
