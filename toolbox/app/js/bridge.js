/* gbOS Toolbox — host bridge.
 *
 * On gbOS the host APK exposes window.gbosToolbox:
 *   read()        -> JSON string with the current state (toolboxd writes it)
 *   prefs.read()  -> JSON string with persisted user preferences
 *   prefs.save(s) -> persist JSON string
 *   cmd(line)     -> enqueue one action for gbos-toolboxd (root)
 *   toast(text)   -> native toast (optional)
 *
 * In a plain browser (design review, this repo) the same API is emulated in
 * memory so every screen is exercisable. The emulation is clearly marked in the
 * footer chip; it never pretends to control hardware.
 */
(function () {
  const host = window.gbosToolbox || null;
  const demo = !host || typeof host.read !== "function";
  const listeners = new Set();
  let demoState = null;
  let demoTimer = null;

  function now() { return Math.floor(Date.now() / 1000); }

  function demoSeed() {
    const t = now();
    return {
      ts: t,
      demo: true,
      linux: {
        installed: true, running: true, version: "Debian 13 (gbos)",
        kernel: "6.18.21-gbos-whl", arch: "x86_64", uptime: "2 h 41 min",
        packages: 1184,
        storage: { total_gb: 465, used_gb: 312, free_gb: 153, linux_gb: 6.8, warn: false },
        apps: [
          { name: "Freebuff", path: "~/Applications/Freebuff.AppImage", icon: "◆", running: true },
          { name: "Claude Desktop", path: "~/Applications/claude-desktop.AppImage", icon: "✳", running: false },
          { name: "Terminal", path: "/usr/bin/gnome-terminal", icon: "▸", running: true }
        ],
        icons: [
          { name: "Navegador", file: "browser.svg" },
          { name: "Editor", file: "editor.png" }
        ],
        health: "ok"
      },
      power: {
        battery: 76, charging: true, ac: true, temp_c: 47,
        cpu_profile: "adaptive", power_mode: "hybrid", cpu_load: 18,
        gpu: { pref: "auto", active: "Intel UHD 630", active_kind: "igpu", apps: [
          { pid: 812, name: "surfaceflinger", node: "renderD128" },
          { pid: 2140, name: "Freebuff", node: "renderD128" }
        ] },
        charge: { mode: "health", limit: 80, hardware: false, forced: false, forced_min: 0, cycles: 214, health_pct: 91 }
      },
      touchbar: {
        connected: true, width: 2170, height: 60, layout: "desktop",
        touch_only: false, gemini: true, isolation: "ok",
        pills: [
          { id: "bright", label: "Brillo", value: 72 },
          { id: "vol", label: "Volumen", value: 38 },
          { id: "kbd", label: "Teclado", value: 45 }
        ],
        shortcuts: [
          { id: "term", label: "Terminal", icon: "▸" },
          { id: "files", label: "Archivos", icon: "▤" },
          { id: "notes", label: "Notas", icon: "✎" }
        ],
        layouts: ["desktop", "chrome", "terminal", "spotify", "youtube", "settings", "editor", "otra"],
        app_layout: { chrome: "chrome", terminal: "terminal", spotify: "spotify" }
      },
      gemini: {
        engine: "cloud", model: "gemini-2.5-flash",
        models: ["gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-2.0-flash", "nano-local"],
        keys: [
          { id: "k1", masked: "AIza…7f2c", enabled: true, priority: 1, status: "ok", quota: "ok" },
          { id: "k2", masked: "AIza…b91d", enabled: true, priority: 2, status: "cooldown", quota: "429" },
          { id: "k3", masked: "AIza…04ae", enabled: false, priority: 3, status: "off", quota: "-" }
        ],
        active_key: "k1", fallback: true, last_error: null,
        params: { temperature: 0.2, max_tokens: 2048 }
      },
      biometrics: {
        touchid: "unavailable", touchid_reason: "SEP sin driver (t2_sep_transport)",
        face: "ready", face_templates: 1, lockscreen: "enabled"
      },
      apps: {
        themed: false, tint: "B3261E", tint_source: "system", tint_mode: "system", night: "dark",
        vault: "/data/gbos-icons", vault_count: 2,
        android: [
          { pkg: "org.mozilla.firefox", label: "Firefox", key: "org.mozilla.firefox", size_mb: 92.4, running: false, icon: "org.mozilla.firefox", themed: false, protected: false },
          { pkg: "com.spotify.music", label: "Spotify", key: "com.spotify.music", size_mb: 61.8, running: true, icon: "com.spotify.music", themed: false, protected: false },
          { pkg: "com.example.demo", label: "Demo", key: "com.example.demo", size_mb: 8.2, running: false, icon: "", themed: false, protected: false },
          { pkg: "org.gbos.toolbox", label: "Toolbox", key: "org.gbos.toolbox", size_mb: 0.3, running: true, icon: "org.gbos.toolbox", themed: false, protected: true }
        ],
        linux: [
          { name: "Freebuff", exec: "~/Applications/Freebuff.AppImage", key: "freebuff", icon: "" },
          { name: "Claude Desktop", exec: "~/Applications/claude-desktop.AppImage", key: "claude-desktop", icon: "" },
          { name: "Terminal", exec: "/usr/bin/gnome-terminal", key: "terminal", icon: "" }
        ],
        result: null
      },
      drivers: { audio: "ok", camera: "ok", input: "ok", touchbar: "ok", sep: "missing", gpu: "ok" },
      bridge: { mounted: true, android: "/storage/emulated/10/…/Shared", linux: "/home/user/Shared", files: 41 },
      updates: { android: "2026.12.01", linux: "2026.12.07", staged: null }
    };
  }

  function state() {
    if (demo) {
      if (!demoState) demoState = demoSeed();
      return demoState;
    }
    try {
      const raw = host.read();
      return raw ? JSON.parse(raw) : { ts: now(), error: "sin estado" };
    } catch (e) {
      return { ts: now(), error: String(e) };
    }
  }

  function emit() { listeners.forEach(fn => { try { fn(); } catch (_) {} }); }

  function start() {
    if (demo) {
      if (!demoTimer) demoTimer = setInterval(emit, 4000);
      return;
    }
    setInterval(emit, 2000);
  }

  function subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn); }

  /* Icono real desde la bóveda (data URI). '' en demo: la UI cae al glifo. */
  function icon(key) {
    if (demo || !host || typeof host.icon !== "function" || !key) return "";
    try { return host.icon(String(key)) || ""; } catch (_) { return ""; }
  }

  function prefsRead() {
    try {
      if (!demo && typeof host.prefsRead === "function") {
        const raw = host.prefsRead();
        return raw ? JSON.parse(raw) : {};
      }
      const raw = localStorage.getItem("gbos.toolbox.prefs");
      return raw ? JSON.parse(raw) : {};
    } catch (_) { return {}; }
  }

  function prefsSave(obj) {
    const raw = JSON.stringify(obj);
    try {
      if (!demo && typeof host.prefsSave === "function") { host.prefsSave(raw); return true; }
      localStorage.setItem("gbos.toolbox.prefs", raw);
      return true;
    } catch (e) { return false; }
  }

  /* Commands: "op|k=v|k=v" with encodeURIComponent values. The backend never
   * logs values whose key is "secret". */
  function cmd(op, args) {
    const parts = [op];
    Object.keys(args || {}).forEach(k => {
      if (args[k] === undefined || args[k] === null) return;
      parts.push(k + "=" + encodeURIComponent(String(args[k])));
    });
    const line = parts.join("|");
    if (demo) { demoApply(op, args || {}); return Promise.resolve({ ok: true, demo: true }); }
    try {
      host.cmd(line);
      return Promise.resolve({ ok: true });
    } catch (e) {
      return Promise.resolve({ ok: false, error: String(e) });
    }
  }

  /* Demo mutations keep the UI honest: only the fields a real backend would
   * change are touched. */
  function demoApply(op, a) {
    const s = state();
    const set = (o, k, v) => { o[k] = v; };
    switch (op) {
      case "gpu.set":
        set(s.power.gpu, "pref", a.mode);
        set(s.power.gpu, "active", a.mode === "dgpu" ? "Radeon Pro 555X" : "Intel UHD 630");
        set(s.power.gpu, "active_kind", a.mode === "dgpu" ? "dgpu" : "igpu");
        break;
      case "charge.set": set(s.power.charge, "mode", a.mode); break;
      case "charge.limit": set(s.power.charge, "limit", Number(a.value)); break;
      case "charge.full":
        s.power.charge.forced = true; s.power.charge.forced_min = 180;
        break;
      case "power.cpu": set(s.power, "cpu_profile", a.profile); break;
      case "power.mode": set(s.power, "power_mode", a.mode); break;
      case "linux.start": set(s.linux, "running", true); break;
      case "linux.stop": set(s.linux, "running", false); break;
      case "linux.restart": s.linux.running = true; break;
      case "touchbar.touchonly": set(s.touchbar, "touch_only", a.on === "true"); break;
      case "touchbar.layout":
        set(s.touchbar, "layout", a.layout);
        if (a.app) s.touchbar.app_layout[a.app] = a.layout;
        break;
      case "touchbar.shortcut.add":
        s.touchbar.shortcuts.push({ id: "s" + Date.now(), label: a.label || "App", icon: a.icon || "▸" });
        break;
      case "touchbar.shortcut.remove":
        s.touchbar.shortcuts = s.touchbar.shortcuts.filter(x => x.id !== a.id);
        break;
      case "touchbar.pill":
        s.touchbar.pills.forEach(p => { if (p.id === a.id) p.value = Number(a.value); });
        break;
      case "gemini.key.add":
        s.gemini.keys.push({
          id: "k" + (s.gemini.keys.length + 1), masked: "AIza…" + Math.random().toString(16).slice(2, 6),
          enabled: true, priority: s.gemini.keys.length + 1, status: "ok", quota: "ok"
        });
        break;
      case "gemini.key.del":
        s.gemini.keys = s.gemini.keys.filter(k => k.id !== a.id);
        break;
      case "gemini.key.enable":
        s.gemini.keys.forEach(k => { if (k.id === a.id) k.enabled = a.on === "true"; });
        break;
      case "gemini.key.move": {
        const i = s.gemini.keys.findIndex(k => k.id === a.id);
        const j = i + Number(a.delta);
        if (i >= 0 && j >= 0 && j < s.gemini.keys.length) {
          const [x] = s.gemini.keys.splice(i, 1);
          s.gemini.keys.splice(j, 0, x);
          s.gemini.keys.forEach((k, n) => { k.priority = n + 1; });
        }
        break;
      }
      case "gemini.model": set(s.gemini, "model", a.model); break;
      case "gemini.test":
        s.gemini.keys.forEach(k => { k.status = k.enabled ? "ok" : "off"; });
        break;
      case "apps.themed": s.apps.themed = a.on === "true"; break;
      case "apps.tint":
        if (a.mode === "manual") { s.apps.tint_mode = "manual"; s.apps.tint = a.tint || s.apps.tint; s.apps.tint_source = "manual"; }
        else { s.apps.tint_mode = "system"; s.apps.tint = "B3261E"; s.apps.tint_source = "system"; }
        break;
      case "apps.icon.grab": {
        const app = s.apps.android.find(x => x.pkg === a.pkg);
        if (app) { app.icon = app.key; s.apps.vault_count += app.icon ? 1 : 0; s.apps.result = { op: "grab", ok: true, msg: "Icono de " + app.label + " guardado", ts: now() }; }
        break;
      }
      case "apps.icon.theme": {
        const app = s.apps.android.find(x => x.pkg === a.pkg);
        if (app && app.icon) {
          app.themed = !app.themed;
          s.apps.result = { op: "theme", ok: true, msg: "Tema " + (app.themed ? "aplicado a " : "quitado de ") + app.label + " (#" + s.apps.tint + " del sistema)", ts: now() };
        }
        else if (app) s.apps.result = { op: "theme", ok: false, msg: "Primero roba el icono de " + app.label, ts: now() };
        break;
      }
      case "apps.uninstall": {
        const app = s.apps.android.find(x => x.pkg === a.pkg);
        if (!app) break;
        if (app.protected) { s.apps.result = { op: "uninstall", ok: false, msg: app.label + " es parte del sistema gbOS", ts: now() }; break; }
        s.apps.android = s.apps.android.filter(x => x.pkg !== a.pkg);
        s.apps.result = { op: "uninstall", ok: true, msg: app.label + " desinstalada" + (a.keep === "1" && app.icon ? "; icono conservado" : ""), ts: now() };
        break;
      }
      case "apps.install": s.apps.result = { op: "install", ok: true, msg: "Instalada " + String(a.path || "").split("/").pop(), ts: now() }; break;
      case "apps.icon.pin": {
        const l = s.apps.linux.find(x => x.name === a.name);
        if (l) l.icon = String(a.pkg || "").split(".").pop();
        s.apps.result = { op: "pin", ok: true, msg: "Icono aplicado a " + a.name, ts: now() };
        break;
      }
      case "apps.refresh": break;
      case "face.enroll": set(s.biometrics, "face_templates", s.biometrics.face_templates + 1); break;
      case "face.clear": set(s.biometrics, "face_templates", 0); break;
      default: break;
    }
    s.ts = now();
    emit();
  }

  window.TB = { demo, state, cmd, icon, prefsRead, prefsSave, subscribe, start, emit };
})();
