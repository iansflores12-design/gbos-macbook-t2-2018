/* gbOS Toolbox — persisted preferences.
 *
 * Everything the user configures in the app (theme, Touch Bar shortcuts and
 * pill order, per-app layouts, Gemini parameters, last power/GPU choice) is
 * stored through the bridge in /data/local/tmp/gbos-toolbox/settings.json.
 * Values are validated and clamped on every load: a corrupt or hand-edited file
 * must never break the app or the daemon.
 */
(function () {
  const DEFAULTS = {
    version: 1,
    theme: "auto",
    linux: { pinned: [] },
    touchbar: {
      shortcuts: [], pills: ["bright", "vol", "kbd"], default_layout: "desktop",
      app_layout: {}, touch_only: false
    },
    gemini: { engine: "cloud", model: "", params: { temperature: 0.2, max_tokens: 2048 } },
    power: { cpu_profile: "adaptive", gpu_pref: "auto", charge_mode: "health", charge_limit: 80 }
  };

  const clamp = (v, lo, hi, dflt) => {
    const n = Number(v);
    return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : dflt;
  };
  const str = (v, dflt, max = 64) =>
    (typeof v === "string" && v.trim() ? v.trim().slice(0, max) : dflt);
  const arr = v => Array.isArray(v) ? v : [];

  function validate(raw) {
    const p = Object.assign({}, DEFAULTS, raw || {});
    p.version = 1;
    if (!["dark", "light", "auto"].includes(p.theme)) p.theme = "auto";

    p.linux = { pinned: arr(p.linux && p.linux.pinned).filter(x => typeof x === "string").slice(0, 64) };

    const tb = p.touchbar || {};
    p.touchbar = {
      shortcuts: arr(tb.shortcuts)
        .filter(s => s && typeof s.id === "string" && typeof s.label === "string")
        .slice(0, 12)
        .map(s => ({
          id: str(s.id, "s", 40),
          label: str(s.label, "App", 24),
          icon: str(s.icon, "▸", 4),
          exec: str(s.exec, "", 200)
        })),
      pills: arr(tb.pills).filter(x => ["bright", "vol", "kbd"].includes(x)).slice(0, 3),
      default_layout: str(tb.default_layout, "desktop", 32),
      app_layout: (tb.app_layout && typeof tb.app_layout === "object") ? Object.fromEntries(
        Object.entries(tb.app_layout).filter(([k, v]) => typeof k === "string" && typeof v === "string").slice(0, 64)
      ) : {},
      touch_only: !!tb.touch_only
    };
    if (!p.touchbar.pills.length) p.touchbar.pills = DEFAULTS.touchbar.pills.slice();

    const g = p.gemini || {};
    p.gemini = {
      engine: ["cloud", "local", "hybrid"].includes(g.engine) ? g.engine : "cloud",
      model: str(g.model, "", 48),
      params: {
        temperature: clamp(g.params && g.params.temperature, 0, 1, 0.2),
        max_tokens: Math.round(clamp(g.params && g.params.max_tokens, 256, 8192, 2048))
      }
    };

    const pw = p.power || {};
    p.power = {
      cpu_profile: ["adaptive", "performance", "balanced", "battery"].includes(pw.cpu_profile) ? pw.cpu_profile : "adaptive",
      gpu_pref: ["auto", "igpu", "dgpu"].includes(pw.gpu_pref) ? pw.gpu_pref : "auto",
      charge_mode: ["off", "health", "smart"].includes(pw.charge_mode) ? pw.charge_mode : "health",
      charge_limit: Math.round(clamp(pw.charge_limit, 60, 100, 80))
    };
    return p;
  }

  let prefs = validate(TB.prefsRead());

  function save() {
    TB.prefsSave(prefs);
  }
  function get() { return prefs; }
  function update(mutator) {
    mutator(prefs);
    prefs = validate(prefs);
    save();
    return prefs;
  }

  window.TBStore = { get, update, save, validate, DEFAULTS };
})();
