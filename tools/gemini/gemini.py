#!/usr/bin/env python3
"""gbOS Gemini client (Linux Toolbox).

Keys live only in ~/.config/gbos-gemini/config.json (mode 0600). They are never
written to the repository, the APK, Android's data partition or a log; every
message printed by this tool masks them.

Schema v2:
  {"version":2,
   "keys":[{"id":"k1","key":"AIza…","enabled":true,"added":"…"}],
   "models":["gemini-2.5-flash", …], "model":"gemini-2.5-flash",
   "params":{"temperature":0.2,"max_output_tokens":2048}}

Fallback order: each enabled key in order, for each model in order. A failed
key is skipped for this request and marked in the status file:
  429 / quota / 403  -> "cooldown"  (next key immediately)
  5xx / timeout      -> one retry with backoff, then "error" (next key)
  local model error  -> "error", try the next model/key
When everything fails the JSON answer carries a readable summary, never a raw
key or a stack trace.

Usage:
  gbos-gemini "pregunta"
  gbos-gemini --prompt-file F --out F
  gbos-gemini --status                 masked key/model status (JSON)
  gbos-gemini --key-add KEY [--model M]
  gbos-gemini --key-del ID | --key-enable ID 0|1 | --key-move ID DELTA
  gbos-gemini --test                   probe every enabled key (1 token)
  gbos-gemini --models m1,m2
  gbos-gemini --params temperature=0.3 max_tokens=1024
"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

CONFIG = os.environ.get("GEMINI_CONFIG",
                        os.path.join(os.path.expanduser("~"), ".config/gbos-gemini/config.json"))
STATE = os.environ.get("GEMINI_STATE",
                       os.path.join(os.path.dirname(CONFIG), "state.json"))
ENDPOINT = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
DEFAULT_MODELS = ["gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-2.0-flash"]


# --- config ---------------------------------------------------------------

def _load_raw():
    try:
        with open(CONFIG, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def load():
    c = _load_raw()
    keys = []
    for k in c.get("keys", []):
        if isinstance(k, dict) and k.get("key"):
            keys.append({"id": str(k.get("id") or "k%d" % (len(keys) + 1)),
                         "key": k["key"],
                         "enabled": bool(k.get("enabled", True)),
                         "added": k.get("added", "")})
    # legacy: api_keys list of strings
    for i, k in enumerate(c.get("api_keys", [])):
        if isinstance(k, str) and k.strip() and all(k != x["key"] for x in keys):
            keys.append({"id": "legacy%d" % (i + 1), "key": k.strip(), "enabled": True, "added": ""})
    env = os.environ.get("GEMINI_API_KEYS") or os.environ.get("GEMINI_API_KEY") or ""
    for i, k in enumerate([x.strip() for x in env.split(",") if x.strip()]):
        if all(k != x["key"] for x in keys):
            keys.append({"id": "env%d" % (i + 1), "key": k, "enabled": True, "added": "env"})
    models = [m for m in (c.get("models") or DEFAULT_MODELS) if isinstance(m, str)]
    model = c.get("model") or (models[0] if models else DEFAULT_MODELS[0])
    params = c.get("params") or {}
    return keys, models or DEFAULT_MODELS, model, params, c


def save(c):
    os.makedirs(os.path.dirname(CONFIG), mode=0o700, exist_ok=True)
    tmp = CONFIG + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(c, f, ensure_ascii=False, indent=2)
    os.replace(tmp, CONFIG)
    try:
        os.chmod(CONFIG, 0o600)
    except OSError:
        pass


def mask(k):
    if not k:
        return "—"
    return (k[:4] + "…" + k[-4:]) if len(k) > 12 else "…" + k[-2:]


def load_state():
    try:
        with open(STATE, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def save_state(s):
    try:
        os.makedirs(os.path.dirname(STATE), mode=0o700, exist_ok=True)
        tmp = STATE + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(s, f)
        os.replace(tmp, STATE)
    except Exception:
        pass


# --- request --------------------------------------------------------------

def _classify(code, body):
    low = (body or "").lower()
    if code == 429 or "quota" in low or "resource_exhausted" in low:
        return "cooldown"
    if code in (401, 403) or "api key" in low or "permission" in low:
        return "cooldown"
    if code >= 500:
        return "error"
    return "error"


def _call(model, key, prompt, system, params, timeout=60):
    body = {
        "contents": [{"role": "user", "parts": [{"text": prompt}]}],
        "generationConfig": {
            "temperature": float(params.get("temperature", 0.2)),
            "maxOutputTokens": int(params.get("max_output_tokens", params.get("max_tokens", 2048))),
        },
    }
    if system:
        body["systemInstruction"] = {"parts": [{"text": system}]}
    req = urllib.request.Request(
        ENDPOINT.format(model=model),
        data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
        headers={"Content-Type": "application/json", "x-goog-api-key": key},
        method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            d = json.load(r)
        text = "".join(p.get("text", "")
                       for x in d.get("candidates", [])
                       for p in x.get("content", {}).get("parts", []))
        if text:
            return {"ok": True, "text": text}
        raise RuntimeError("respuesta vacía del modelo")
    except urllib.error.HTTPError as e:
        detail = ""
        try:
            detail = e.read().decode("utf-8", "replace")[:300]
        except Exception:
            pass
        return {"ok": False, "kind": _classify(e.code, detail),
                "error": "%s %s" % (e.code, detail.split('"message":')[-1][:120].strip(' "}'))}
    except Exception as e:
        return {"ok": False, "kind": "error", "error": type(e).__name__ + ": " + str(e)[:120]}


def ask(prompt, model=None, system=None):
    keys, models, current, params, _ = load()
    keys = [k for k in keys if k["enabled"]]
    if not keys:
        return {"ok": False, "error": "No hay ninguna API key activa. Añádela en Toolbox → Gemini."}
    candidates = [model] if model else ([current] if current in models else []) + \
        [m for m in models if m != current]
    st = load_state()
    st.setdefault("keys", {})
    attempts = []
    last = None
    for cand in candidates:
        for k in keys:
            res = _call(cand, k["key"], prompt, system, params)
            if res["ok"]:
                st["keys"][k["id"]] = {"status": "ok", "model": cand, "at": int(time.time())}
                st["active_key"] = k["id"]
                st["active_model"] = cand
                st["last_error"] = None
                save_state(st)
                return {"ok": True, "model": cand, "key": k["id"], "text": res["text"]}
            # one controlled retry for transient errors
            if res.get("kind") == "error":
                time.sleep(0.6)
                res2 = _call(cand, k["key"], prompt, system, params)
                if res2["ok"]:
                    st["keys"][k["id"]] = {"status": "ok", "model": cand, "at": int(time.time())}
                    st["active_key"] = k["id"]; st["active_model"] = cand; st["last_error"] = None
                    save_state(st)
                    return {"ok": True, "model": cand, "key": k["id"], "text": res2["text"]}
                res = res2
            attempts.append({"model": cand, "key": k["id"], "error": res.get("error", "")})
            st["keys"][k["id"]] = {"status": res.get("kind", "error"),
                                   "error": res.get("error", "")[:160],
                                   "at": int(time.time())}
            last = res.get("error", "sin respuesta")
    st["last_error"] = last
    save_state(st)
    tried_keys = len({a["key"] for a in attempts})
    return {"ok": False,
            "error": "Todas las opciones fallaron (%d clave(s), %d modelo(s)). Último error: %s"
                     % (tried_keys, len(candidates), last),
            "attempts": attempts[-4:]}


# --- key management --------------------------------------------------------

def status():
    keys, models, model, params, _ = load()
    st = load_state()
    out = []
    for i, k in enumerate(keys):
        info = st.get("keys", {}).get(k["id"], {})
        out.append({"id": k["id"], "masked": mask(k["key"]), "enabled": k["enabled"],
                    "priority": i + 1, "status": info.get("status", "unknown" if k["enabled"] else "off"),
                    "quota": "429" if info.get("status") == "cooldown" else "ok"})
    return {"ok": True, "engine": "cloud" if keys else "local", "model": model,
            "models": models, "keys": out, "active_key": st.get("active_key"),
            "fallback": True, "last_error": st.get("last_error"),
            "params": {"temperature": params.get("temperature", 0.2),
                       "max_tokens": params.get("max_output_tokens", 2048)}}


def key_add(value, model=None):
    if len(value.strip()) < 12:
        return {"ok": False, "error": "clave demasiado corta"}
    c = _load_raw()
    keys = c.get("keys") or []
    keys.append({"id": "k%d" % (len(keys) + 1), "key": value.strip(),
                 "enabled": True, "added": time.strftime("%Y-%m-%d %H:%M")})
    c["keys"] = keys
    c["version"] = 2
    if model:
        c["model"] = model
        c.setdefault("models", [])
        if model not in c["models"]:
            c["models"].insert(0, model)
    save(c)
    return {"ok": True, **status()}


def key_del(kid):
    c = _load_raw()
    before = len(c.get("keys") or [])
    c["keys"] = [k for k in (c.get("keys") or []) if k.get("id") != kid]
    if len(c["keys"]) == before:
        return {"ok": False, "error": "no existe esa clave"}
    save(c)
    return {"ok": True, **status()}


def key_enable(kid, on):
    c = _load_raw()
    for k in c.get("keys") or []:
        if k.get("id") == kid:
            k["enabled"] = bool(on)
            save(c)
            return {"ok": True, **status()}
    return {"ok": False, "error": "no existe esa clave"}


def key_move(kid, delta):
    c = _load_raw()
    keys = c.get("keys") or []
    idx = next((i for i, k in enumerate(keys) if k.get("id") == kid), -1)
    if idx < 0:
        return {"ok": False, "error": "no existe esa clave"}
    j = max(0, min(len(keys) - 1, idx + int(delta)))
    keys.insert(j, keys.pop(idx))
    c["keys"] = keys
    save(c)
    return {"ok": True, **status()}


def test_keys():
    keys, models, model, params, _ = load()
    results = []
    st = load_state(); st.setdefault("keys", {})
    for k in keys:
        if not k["enabled"]:
            results.append({"id": k["id"], "masked": mask(k["key"]), "ok": False, "status": "off"})
            continue
        res = _call(model, k["key"], "ping", None, {"temperature": 0, "max_output_tokens": 1})
        st["keys"][k["id"]] = {"status": "ok" if res["ok"] else res.get("kind", "error"),
                               "error": res.get("error", "")[:120], "at": int(time.time())}
        results.append({"id": k["id"], "masked": mask(k["key"]), "ok": res["ok"],
                        "status": "ok" if res["ok"] else res.get("kind"),
                        "error": res.get("error") if not res["ok"] else None})
    save_state(st)
    return {"ok": all(r["ok"] for r in results if r["status"] != "off"), "results": results}


def set_models(csv):
    c = _load_raw()
    models = [m.strip() for m in csv.split(",") if m.strip()]
    if not models:
        return {"ok": False, "error": "lista vacía"}
    c["models"] = models
    c["model"] = models[0]
    c["version"] = 2
    save(c)
    return {"ok": True, **status()}


def set_params(pairs):
    c = _load_raw()
    p = c.get("params") or {}
    for pair in pairs:
        if "=" not in pair:
            continue
        k, v = pair.split("=", 1)
        try:
            p["max_output_tokens" if k in ("max_tokens", "max_output_tokens") else k] = float(v) \
                if "." in v else int(v)
        except ValueError:
            continue
    c["params"] = p
    c["version"] = 2
    save(c)
    return {"ok": True, **status()}


def set_model(m):
    c = _load_raw()
    c["model"] = m
    c.setdefault("models", [])
    if m not in c["models"]:
        c["models"].insert(0, m)
    c["version"] = 2
    save(c)
    return {"ok": True, **status()}


# --- CLI -------------------------------------------------------------------

def parse(argv):
    opts, words = {}, []
    i = 0
    while i < len(argv):
        a = argv[i]
        nxt = argv[i + 1] if i + 1 < len(argv) else None
        if a in ("--model", "-m") and nxt:
            opts["model"] = nxt; i += 2
        elif a in ("--out", "-o") and nxt:
            opts["out"] = nxt; i += 2
        elif a in ("--prompt-file", "-f") and nxt:
            opts["file"] = nxt; i += 2
        elif a in ("--system", "-s") and nxt:
            opts["system"] = nxt; i += 2
        elif a == "--status":
            opts["status"] = True; i += 1
        elif a == "--test":
            opts["test"] = True; i += 1
        elif a == "--key-add" and nxt:
            opts["key_add"] = nxt; i += 2
        elif a == "--key-del" and nxt:
            opts["key_del"] = nxt; i += 2
        elif a == "--key-enable" and nxt:
            opts["key_enable"] = (nxt, argv[i + 2] if i + 2 < len(argv) else "1"); i += 3
        elif a == "--key-move" and nxt:
            opts["key_move"] = (nxt, argv[i + 2] if i + 2 < len(argv) else "1"); i += 3
        elif a == "--models" and nxt:
            opts["models"] = nxt; i += 2
        elif a == "--params":
            opts["params"] = []; i += 1
            while i < len(argv) and not argv[i].startswith("--"):
                opts["params"].append(argv[i]); i += 1
        elif a == "--set-model" and nxt:
            opts["set_model"] = nxt; i += 2
        elif a in ("--help", "-h"):
            print(__doc__); sys.exit(0)
        else:
            words.append(a); i += 1
    return opts, words


def emit(obj, out=None):
    text = json.dumps(obj, ensure_ascii=False)
    if out:
        tmp = out + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(text + "\n")
        os.replace(tmp, out)
    else:
        print(text)


def main():
    opts, words = parse(sys.argv[1:])
    if opts.get("status"):
        emit(status()); return 0
    if opts.get("test"):
        r = test_keys(); emit(r); return 0 if r["ok"] else 1
    if "key_add" in opts:
        r = key_add(opts["key_add"], opts.get("model")); emit(r); return 0 if r["ok"] else 1
    if "key_del" in opts:
        r = key_del(opts["key_del"]); emit(r); return 0 if r["ok"] else 1
    if "key_enable" in opts:
        kid, on = opts["key_enable"]
        r = key_enable(kid, on not in ("0", "false", "off")); emit(r); return 0 if r["ok"] else 1
    if "key_move" in opts:
        kid, d = opts["key_move"]
        r = key_move(kid, d); emit(r); return 0 if r["ok"] else 1
    if "models" in opts:
        r = set_models(opts["models"]); emit(r); return 0
    if "set_model" in opts:
        r = set_model(opts["set_model"]); emit(r); return 0
    if "params" in opts:
        r = set_params(opts["params"]); emit(r); return 0

    try:
        if opts.get("file"):
            with open(opts["file"], "r", encoding="utf-8") as f:
                text = f.read()
        else:
            text = "" if sys.stdin.isatty() else sys.stdin.read()
            if not text.strip():
                text = " ".join(words)
    except Exception as e:
        emit({"ok": False, "error": "No pude leer el prompt: %s" % e}, opts.get("out")); return 1
    text = text.strip()
    res = ask(text, model=opts.get("model"), system=opts.get("system")) if text \
        else {"ok": False, "error": "Prompt vacío"}
    emit(res, opts.get("out"))
    return 0 if res.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
