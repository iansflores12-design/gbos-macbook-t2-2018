#!/bin/sh
# Run inside Linux Toolbox. Reads the key without echo and stores it in the persistent Linux home.
set -eu
D=${XDG_CONFIG_HOME:-$HOME/.config}/gbos-gemini
CONFIG=$D/config.json
mkdir -p "$D"
[ -f "$CONFIG" ] || cp /usr/local/share/gbos-gemini/config.example.json "$CONFIG"
printf 'Gemini API key: '
stty -echo
IFS= read -r KEY
stty echo
printf '\n'
[ -n "$KEY" ] || exit 1
python3 - "$CONFIG" "$KEY" <<'PY'
import json,sys
p,k=sys.argv[1],sys.argv[2]
try:
    with open(p,encoding='utf-8') as f: c=json.load(f)
except Exception:
    c={}
keys=c.setdefault('api_keys',[])
if k not in keys: keys.insert(0,k)
with open(p,'w',encoding='utf-8') as f: json.dump(c,f,ensure_ascii=False,indent=2); f.write('\n')
PY
chmod 600 "$CONFIG"
unset KEY
printf 'Gemini key saved locally; it is not part of the repository.\n'
