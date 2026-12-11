/* gbOS Toolbox — shell: navigation, theme, live state loop. */
(function () {
  const { $, $$, esc, chip } = TBUI;
  const view = $("#view");
  let current = "linux";
  let lastTs = 0;
  let ctx = null;

  function applyTheme() {
    const pref = TBStore.get().theme;
    const dark = pref === "dark" || (pref === "auto" && window.matchMedia("(prefers-color-scheme: dark)").matches);
    document.documentElement.dataset.theme = dark ? "dark" : "light";
    document.querySelector('meta[name="theme-color"]')?.setAttribute("content", dark ? "#0E0F12" : "#FDF8FF");
  }

  function statusRow(s) {
    const d = s.drivers || {};
    const ok = v => ["ok", "ready"].includes(v);
    const items = [
      { label: "Linux", v: s.linux && s.linux.running ? "ok" : "warn" },
      { label: "Audio", v: d.audio },
      { label: "Cámara", v: d.camera },
      { label: "Touch Bar", v: s.touchbar && s.touchbar.connected ? "ok" : "warn" },
      { label: "GPU", v: d.gpu }
    ];
    return items.map(i => chip(i.label, ok(i.v) ? "ok" : "warn", true)).join("") +
      (s.demo ? chip("Demo", "outline", false) : "");
  }

  function buildCtx() {
    return {
      state: () => TB.state(),
      refresh(force) { render(force); }
    };
  }

  function render(force) {
    const s = TB.state();
    const mod = window.TBModules[current];
    if (!mod) return;
    // Do not clobber a sheet or an in-progress slider/text field.
    const interacting = document.querySelector("#sheetRoot .sheet") ||
      (document.activeElement && ["INPUT", "SELECT", "TEXTAREA"].includes(document.activeElement.tagName));
    if (interacting && !force) return;
    if (!force && s.ts === lastTs) return;
    lastTs = s.ts;

    $("#viewTitle").textContent = mod.title;
    $("#viewSub").textContent = mod.sub;
    $("#statusRow").innerHTML = statusRow(s);

    const scroll = view.scrollTop;
    // Render into a fresh container so the module's listeners are bound to it
    // and released with it. Binding to the persistent #view would stack a new
    // handler on every refresh and fire each action N times.
    const body = document.createElement("div");
    body.className = "view-body" + (force ? " juice-enter" : "");
    body.innerHTML = mod.render(s);
    view.replaceChildren(body);
    view.scrollTop = scroll;
    mod.bind(body, ctx);
  }

  function go(name) {
    if (!window.TBModules[name]) return;
    current = name;
    $$(".nav-item").forEach(b => b.setAttribute("aria-current", b.dataset.view === name ? "page" : "false"));
    lastTs = 0;
    render(true);
    view.focus({ preventScroll: true });
  }

  function boot() {
    ctx = buildCtx();
    applyTheme();
    TB.start();
    TB.subscribe(() => render(false));

    $$(".nav-item").forEach(b => b.addEventListener("click", () => go(b.dataset.view)));

    $("#themeToggle").addEventListener("click", () => {
      const order = ["auto", "dark", "light"];
      const next = order[(order.indexOf(TBStore.get().theme) + 1) % order.length];
      TBStore.update(p => { p.theme = next; });
      applyTheme();
      TBUI.snack("Tema: " + next);
    });

    $("#refreshBtn").addEventListener("click", () => {
      TB.cmd("refresh", {});
      render(true);
      TBUI.snack("Estado actualizado");
    });

    window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", applyTheme);

    // Keyboard navigation between modules (desktop convenience).
    document.addEventListener("keydown", e => {
      if (e.altKey || e.metaKey || e.ctrlKey) return;
      const order = ["linux", "power", "touchbar", "gemini", "apps"];
      if (e.key === "ArrowRight" && e.target === document.body) go(order[(order.indexOf(current) + 1) % order.length]);
      if (e.key === "ArrowLeft" && e.target === document.body) go(order[(order.indexOf(current) + order.length - 1) % order.length]);
    });

    go("linux");
    setInterval(() => render(false), 2500);
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
  else boot();
})();
