#!/bin/sh
# Off-device checks for the native Toolbox (toolbox/host/src).
#   1. every command the app can emit is a case label in gbos-toolboxd
#   2. every state.json path the pages read exists in the daemon's real output
#   3. Cmd.line encodes like encodeURIComponent (plain JVM, no Android)
# Needs: javac, python3, the Android SDK android.jar (for the compile step only).
G=$(cd "$(dirname "$0")/../.." && pwd)
SRC=$G/toolbox/host/src/org/gbos/toolbox
T=$(mktemp -d "${TMPDIR:-/tmp}/gbos-tbx.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
GBOS_STATE=$T GBOS_G=$G sh "$G/toolbox/bin/gbos-toolboxd" --once >/dev/null 2>&1
python3 -I - "$G" "$T/gbos-toolbox/state.json" <<'PY'
import json, re, sys, glob
g, sj = sys.argv[1], sys.argv[2]
src = "".join(open(f, encoding="utf-8").read() for f in glob.glob(g + "/toolbox/host/src/org/gbos/toolbox/*.java"))
d = open(g + "/toolbox/bin/gbos-toolboxd", encoding="utf-8").read()
labels = set()
for m in re.finditer(r'^\s{4}([a-z][a-z0-9.*_|-]*)\)', d, re.M):
    labels |= set(m.group(1).split("|"))
ops = set(re.findall(r'h\.quiet\("([a-z][a-z.]+)"', src)) | set(re.findall(r'h\.send\("[^"]*",\s*"([a-z][a-z.]+)"', src)) | {"refresh"}
bad = sorted(o for o in ops if o not in labels and not any(l.endswith("*") and o.startswith(l[:-1]) for l in labels))
print("ops emitted: %d, unknown to the daemon: %s" % (len(ops), bad or "none"))
st = json.load(open(sj))
def has(o, path):
    for k in path.split("."):
        if not isinstance(o, dict) or k not in o: return False
        o = o[k]
    return True
paths = set(re.findall(r'J\.(?:s|b|n|a|o)\(st, "([a-z_]+(?:\.[a-z_]+)+)"', src))
dyn = {"drivers.audio", "drivers.camera", "drivers.input", "drivers.touchbar", "drivers.sep", "drivers.gpu"}
missing = sorted(p for p in paths if not has(st, p) and p not in dyn)
miss_dyn = sorted(p for p in dyn if not has(st, p))
print("state paths read: %d, missing in state.json: %s" % (len(paths) + len(dyn), (missing + miss_dyn) or "none"))
# 3. argument keys: each key an op is sent with must be read by that op's branch of the daemon
def args_of(call):
    out, cur, depth, q = [], "", 0, False
    for ch in call:
        if ch == '"': q = not q
        if not q and ch in "([": depth += 1
        if not q and ch in ")]": depth -= 1
        if not q and depth == 0 and ch == ",": out.append(cur.strip()); cur = ""
        else: cur += ch
    out.append(cur.strip())
    return out
def lit(a):
    m = re.fullmatch(r'"([^"]*)"', a or "")
    return m.group(1) if m else None
def branch(op):
    m = re.search(r'^\s{4}(?:[a-z0-9.*_|-]+\|)?' + re.escape(op) + r'(?:\|[a-z0-9.*_|-]+)?\)(.*?)(?=^\s{4}[a-z][a-z0-9.*_|-]*\)|^\s{2}esac|\Z)', d, re.M | re.S)
    return m.group(0) if m else ""
badargs = []
for m in re.finditer(r'h\.(quiet|send)\((.*?)\);', src, re.S):
    a = args_of(m.group(2))
    if m.group(1) == "quiet": op, rest = lit(a[0]), a[1:]
    else: op, rest = lit(a[1]) if len(a) > 1 else None, a[2:]
    if not op: continue
    body = branch(op)
    for k in rest[0::2]:
        key = lit(k)
        if key and not re.search(r'kv "\$line" "?' + re.escape(key) + r'"?', body):
            badargs.append(op + ":" + key)
print("op arguments the daemon does not read: %s" % (sorted(set(badargs)) or "none"))
# 4. item fields: every key the pages read must be written by something that builds that JSON
pool = d
for f in glob.glob(g + "/power/*.sh") + [g + "/tools/gemini/gemini.py", g + "/linux/share/rootfs/usr/local/bin/gbos-gemini"]:
    try: pool += open(f, encoding="utf-8").read()
    except OSError: pass
fields = set(re.findall(r'opt(?:String|Int|Boolean|Double)\("([a-z_]+)"', src))
nofield = sorted(f for f in fields if not re.search(r'\\?"' + re.escape(f) + r'\\?"', pool))
print("item fields read: %d, never written by the daemon or its helpers: %s" % (len(fields), nofield or "none"))
sys.exit(1 if bad or missing or miss_dyn or badargs or nofield else 0)
PY
rc=$?
mkdir -p "$T/j" && cat > "$T/CmdTest.java" <<'JAVA'
package org.gbos.toolbox;
public class CmdTest {
    public static void main(String[] a) {
        String got = Cmd.line("gemini.key.add", "secret", "a b&c|d=e+f", "model", null, "x", "ñ");
        String want = "gemini.key.add|secret=a%20b%26c%7Cd%3De%2Bf|x=%C3%B1";
        if (!got.equals(want)) { System.out.println("FAIL " + got); System.exit(1); }
        System.out.println("Cmd.line encoding ok");
    }
}
JAVA
javac -d "$T/j" "$SRC/Cmd.java" "$T/CmdTest.java" 2>&1 | grep -v '^Note' ; java -cp "$T/j" org.gbos.toolbox.CmdTest || rc=1
exit $rc
