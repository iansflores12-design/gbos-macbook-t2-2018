#!/usr/bin/env node
/* gbOS Toolbox — MCP server (stdio, JSON-RPC 2.0)
 *
 * Used during Toolbox design and maintenance to keep the UI honest:
 *   tools/list                 what this server can inspect
 *   tools/call toolbox_state   live daemon state (or the demo snapshot)
 *   tools/call toolbox_modules module map rendered from the app sources
 *   tools/call validate_tokens M3 token presence + WCAG contrast, light/dark
 *   tools/call validate_prefs  coerce/validate a settings.json before shipping
 *   tools/call touchbar_spec   native geometry + isolation contract
 *   resources/read             gbos://toolbox/state, gbos://touchbar/spec
 *
 * No dependencies: node server.js, then speak JSON-RPC on stdin/stdout.
 * Docs: docs/MCP.md.
 */
"use strict";
const fs = require("fs");
const path = require("path");

const ROOT = path.resolve(__dirname, "..", "..");        // gbos/
const APP = path.join(ROOT, "toolbox", "app");
const STATE_FILE = process.env.GBOS_TOOLBOX_STATE ||
  "/data/local/tmp/gbos-toolbox/state.json";

const SERVER = { name: "gbos-toolbox", version: "1.0.0" };

/* --- helpers ------------------------------------------------------------- */

function readFileSafe(p) {
  try { return fs.readFileSync(p, "utf8"); } catch (_) { return null; }
}

function parseTokens(css) {
  const sets = { light: {}, dark: {} };
  const blocks = [
    ["light", /:root\s*\{([\s\S]*?)\n\}/],
    ["dark", /\[data-theme="dark"\]\s*\{([\s\S]*?)\n\}/]
  ];
  for (const [name, re] of blocks) {
    const m = css.match(re);
    if (!m) continue;
    const body = m[1];
    const decl = /--([a-z0-9-]+)\s*:\s*([^;]+);/gi;
    let d;
    while ((d = decl.exec(body))) sets[name][d[1]] = d[2].trim();
  }
  return sets;
}

function luminance(hex) {
  const h = hex.replace("#", "");
  if (!/^[0-9a-f]{6}$/i.test(h)) return null;
  const rgb = [0, 2, 4].map(i => parseInt(h.slice(i, i + 2), 16) / 255)
    .map(v => (v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)));
  return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
}

function contrast(a, b) {
  const la = luminance(a), lb = luminance(b);
  if (la === null || lb === null) return null;
  const [hi, lo] = la > lb ? [la, lb] : [lb, la];
  return Math.round(((hi + 0.05) / (lo + 0.05)) * 100) / 100;
}

const REQUIRED = [
  "primary", "on-primary", "primary-container", "on-primary-container",
  "secondary-container", "tertiary-container", "surface", "surface-low",
  "surface-container", "surface-high", "surface-highest", "on-surface",
  "on-surface-variant", "outline", "outline-variant", "error", "error-container"
];

const PAIRS = [
  ["on-surface", "surface", 4.5, "body text"],
  ["on-surface-variant", "surface", 4.5, "secondary text"],
  ["on-primary", "primary", 4.5, "filled button label"],
  ["on-primary-container", "primary-container", 4.5, "tonal container text"],
  ["error", "error-container", 4.5, "error text"],
  ["outline", "surface", 3.0, "outline/icon"]
];

function validateTokens() {
  const css = readFileSafe(path.join(APP, "styles.css"));
  if (!css) throw new Error("styles.css not found");
  const sets = parseTokens(css);
  const issues = [];
  const results = {};
  for (const theme of ["light", "dark"]) {
    const t = sets[theme];
    const missing = REQUIRED.filter(k => !t[k]);
    if (missing.length) issues.push(`${theme}: missing tokens: ${missing.join(", ")}`);
    const pairs = [];
    for (const [fg, bg, min, what] of PAIRS) {
      if (!t[fg] || !t[bg]) continue;
      const c = contrast(t[fg], t[bg]);
      const ok = c !== null && c >= min;
      if (!ok) issues.push(`${theme}: ${fg} on ${bg} = ${c}:1 < ${min} (${what})`);
      pairs.push({ fg, bg, ratio: c, min, ok });
    }
    // M3 elevation ladder: each surface container step must be lighter than
    // the previous one, so tonal elevation reads without shadows.
    const ladder = ["surface", "surface-low", "surface-container", "surface-high", "surface-highest"];
    const lum = ladder.map(k => [k, luminance(t[k] || "")]);
    for (let i = 1; i < lum.length; i++) {
      const [pk, pv] = lum[i - 1], [ck, cv] = lum[i];
      if (pv === null || cv === null) continue;
      if (theme === "dark" ? cv <= pv : cv >= pv) {
        issues.push(`${theme}: elevation ladder broken (${ck} not ${theme === "dark" ? "lighter" : "darker"} than ${pk})`);
      }
    }
    results[theme] = pairs;
  }
  return { ok: issues.length === 0, issues, pairs: results, tokens: sets };
}

function moduleMap() {
  const files = fs.readdirSync(path.join(APP, "js", "modules")).filter(f => f.endsWith(".js"));
  return files.map(f => {
    const src = readFileSafe(path.join(APP, "js", "modules", f)) || "";
    const head = (src.match(/^\/\*\s*Toolbox\s*·\s*([^\n*]+)/) || [])[1]
      || (src.match(/^\/\*\s*(.+?)\s*\*\//) || [])[1] || f;
    const title = head.replace(/^Toolbox\s*·\s*/, "");
    const sub = (src.match(/sub:\s*"([^"]+)"/) || [])[1] || "";
    const ops = Array.from(new Set((src.match(/TB\.cmd\("([a-z.]+)"/g) || [])
      .map(s => s.replace(/TB\.cmd\("/, "").replace(/"$/, ""))));
    return { file: f, title, sub, actions: ops };
  });
}

const PREFS_RULES = {
  theme: ["dark", "light", "auto"],
  charge_mode: ["off", "health", "smart"],
  gpu_pref: ["auto", "igpu", "dgpu"],
  cpu_profile: ["adaptive", "performance", "balanced", "battery"]
};

function validatePrefs(obj) {
  if (!obj || typeof obj !== "object") throw new Error("prefs must be an object");
  const issues = [];
  if (!PREFS_RULES.theme.includes(obj.theme)) {
    issues.push(`theme dropped: ${JSON.stringify(obj.theme)}`);
    obj.theme = "auto";
  }
  const p = obj.power || {};
  for (const [k, allowed] of [["charge_mode", PREFS_RULES.charge_mode],
                              ["gpu_pref", PREFS_RULES.gpu_pref],
                              ["cpu_profile", PREFS_RULES.cpu_profile]]) {
    if (p[k] !== undefined && !allowed.includes(p[k])) {
      issues.push(`power.${k} dropped: ${JSON.stringify(p[k])}`);
      delete p[k];
    }
  }
  const tb = obj.touchbar || {};
  if (tb.pills && (!Array.isArray(tb.pills) || tb.pills.some(x => !["bright", "vol", "kbd"].includes(x)))) {
    issues.push("touchbar.pills invalid; reset to defaults");
    tb.pills = ["bright", "vol", "kbd"];
  }
  const g = (obj.gemini && obj.gemini.params) || {};
  if (g.temperature !== undefined && (g.temperature < 0 || g.temperature > 1)) {
    issues.push("gemini.params.temperature clamped to 0..1");
    g.temperature = Math.min(1, Math.max(0, Number(g.temperature) || 0.2));
  }
  if (g.max_tokens !== undefined && (g.max_tokens < 256 || g.max_tokens > 8192)) {
    issues.push("gemini.params.max_tokens clamped to 256..8192");
    g.max_tokens = Math.min(8192, Math.max(256, Math.round(Number(g.max_tokens) || 2048)));
  }
  return { ok: issues.length === 0, issues, value: obj };
}

function toolboxState() {
  const raw = readFileSafe(STATE_FILE);
  if (!raw) {
    return { live: false, note: `no state at ${STATE_FILE} (running outside gbOS)`, state: null };
  }
  try { return { live: true, state: JSON.parse(raw) }; }
  catch (e) { return { live: false, error: "invalid state.json: " + e.message }; }
}

function touchbarSpec() {
  const conf = readFileSafe(path.join(ROOT, "touchbar", "panel.conf")) || "";
  const get = k => {
    const v = (conf.match(new RegExp(`^${k}=(.*)$`, "m")) || [])[1];
    return v === undefined ? undefined : v.replace(/\s+#.*$/, "").replace(/^"|"$/g, "").trim();
  };
  return {
    width: Number(get("PANEL_WIDTH") || 2170),
    height: Number(get("PANEL_HEIGHT") || 60),
    calibration: get("INPUT_CALIBRATION") || "1 0 0 0 1 0",
    grab: get("INPUT_GRAB") === "1",
    excludeFromCompositor: get("TB_EXCLUDE_FROM_COMPOSITOR") === "1",
    requireSeparateCard: get("TB_REQUIRE_SEPARATE_CARD") === "1",
    guardMainDisplay: get("GUARD_RO_WM_SIZE") === "1",
    modelFile: "/data/local/tmp/gbos-touchbar.drm",
    watchdog: {
      interval: Number(get("WATCHDOG_INTERVAL") || 5),
      maxRestarts: Number(get("WATCHDOG_MAX_RESTARTS") || 8)
    }
  };
}

/* --- MCP methods --------------------------------------------------------- */

const TOOLS = [
  {
    name: "toolbox_state",
    description: "Live Toolbox daemon state, or a clear note when not running on gbOS.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false }
  },
  {
    name: "toolbox_modules",
    description: "Modules, titles and the actions each one sends to the daemon.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false }
  },
  {
    name: "validate_tokens",
    description: "Validate Material 3 tokens and WCAG contrast for light and dark.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false }
  },
  {
    name: "validate_prefs",
    description: "Validate/coerce a settings.json object before it ships.",
    inputSchema: {
      type: "object",
      properties: { prefs: { type: "object" } },
      required: ["prefs"]
    }
  },
  {
    name: "touchbar_spec",
    description: "Touch Bar native geometry, input mapping and isolation contract.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false }
  }
];

function callTool(name, args) {
  switch (name) {
    case "toolbox_state": return toolboxState();
    case "toolbox_modules": return { modules: moduleMap() };
    case "validate_tokens": return validateTokens();
    case "validate_prefs": return validatePrefs(args && args.prefs);
    case "touchbar_spec": return touchbarSpec();
    default: throw new Error("unknown tool: " + name);
  }
}

function respond(id, result) {
  process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id, result }) + "\n");
}
function fail(id, code, message) {
  process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id, error: { code, message } }) + "\n");
}

function handle(msg) {
  const { id, method, params } = msg;
  if (method === "initialize") {
    return respond(id, {
      protocolVersion: (params && params.protocolVersion) || "2024-11-05",
      capabilities: { tools: {}, resources: {} },
      serverInfo: SERVER
    });
  }
  if (method === "notifications/initialized") return;   // notification: no reply
  if (method === "tools/list") return respond(id, { tools: TOOLS });
  if (method === "tools/call") {
    const name = params && params.name;
    try {
      const out = callTool(name, (params && params.arguments) || {});
      return respond(id, {
        content: [{ type: "text", text: JSON.stringify(out, null, 2) }],
        isError: out && out.ok === false
      });
    } catch (e) {
      return respond(id, {
        content: [{ type: "text", text: "error: " + e.message }],
        isError: true
      });
    }
  }
  if (method === "resources/list") {
    return respond(id, {
      resources: [
        { uri: "gbos://toolbox/state", name: "Toolbox state", mimeType: "application/json" },
        { uri: "gbos://touchbar/spec", name: "Touch Bar spec", mimeType: "application/json" },
        { uri: "gbos://branding/palette", name: "Branding palette", mimeType: "application/json" }
      ]
    });
  }
  if (method === "resources/read") {
    const uri = params && params.uri;
    let text = "";
    if (uri === "gbos://toolbox/state") text = JSON.stringify(toolboxState(), null, 2);
    else if (uri === "gbos://touchbar/spec") text = JSON.stringify(touchbarSpec(), null, 2);
    else if (uri === "gbos://branding/palette") text = readFileSafe(path.join(ROOT, "branding", "palette.json")) || "{}";
    else return fail(id, -32602, "unknown resource " + uri);
    return respond(id, { contents: [{ uri, mimeType: "application/json", text }] });
  }
  if (method === "ping") return respond(id, {});
  return fail(id, -32601, "method not found: " + method);
}

let buffer = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", chunk => {
  buffer += chunk;
  let idx;
  while ((idx = buffer.indexOf("\n")) >= 0) {
    const line = buffer.slice(0, idx).trim();
    buffer = buffer.slice(idx + 1);
    if (!line) continue;
    let msg;
    try { msg = JSON.parse(line); } catch (_) { continue; }
    try { handle(msg); } catch (e) { fail(msg.id, -32603, e.message); }
  }
});
process.stdin.on("end", () => process.exit(0));
