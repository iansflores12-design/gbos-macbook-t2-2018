#!/bin/sh
# Run inside Linux Toolbox. Never pass a key on shared shell history.
set -eu
D=/data/gbos-linux/.gemini
mkdir -p "$D"
CONFIG="$D/config.json"
[ -f "$CONFIG" ] || cp /postinstall/gbos/tools/gemini/config.example.json "$CONFIG"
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
    c=json.load(open(p,encoding='utf-8'))
except Exception:
    c={}
keys=c.setdefault('api_keys',[])
if k not in keys:
    keys.insert(0,k)
open(p,'w',encoding='utf-8').write(json.dumps(c,ensure_ascii=False,indent=2)+'\n')
PY
chmod 600 "$CONFIG"
unset KEY
printf 'Saved locally; no key was written to the repository.\n'
