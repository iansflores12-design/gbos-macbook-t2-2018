/* gbOS Toolbox — DOM and feedback helpers. */
(function () {
  const esc = s => String(s === undefined || s === null ? "" : s)
    .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&#39;");

  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  function statusClass(v) {
    if (["ok", "ready", "running", "enabled", "available"].includes(v)) return "ok";
    if (["warn", "cooldown", "degraded", "missing", "unavailable", "off"].includes(v)) return "warn";
    if (["err", "error", "failed"].includes(v)) return "err";
    return "";
  }

  function chip(label, cls, dot) {
    return `<span class="chip ${esc(cls || "")}">${dot === false ? "" : '<span class="dot"></span>'}${esc(label)}</span>`;
  }

  function stat(value, key, note) {
    return `<div class="stat"><span class="v">${esc(value)}</span><span class="k">${esc(key)}</span>${note ? `<span class="n">${esc(note)}</span>` : ""}</div>`;
  }

  function meter(pct, cls) {
    const v = Math.max(0, Math.min(100, Number(pct) || 0));
    return `<div class="meter ${esc(cls || "")}" role="progressbar" aria-valuenow="${v}" aria-valuemin="0" aria-valuemax="100"><i style="width:${v}%"></i></div>`;
  }

  let snackTimer = null;
  function snack(text, kind) {
    const root = $("#snackRoot");
    root.innerHTML = `<div class="snackbar juice-enter ${kind === "error" ? "error" : ""}" role="status">${esc(text)}</div>`;
    clearTimeout(snackTimer);
    snackTimer = setTimeout(() => { root.innerHTML = ""; }, kind === "error" ? 5200 : 3200);
  }

  function sheet({ title, hint, body, actions, onMount, wide }) {
    const root = $("#sheetRoot");
    root.innerHTML = `
      <div class="scrim juice-scrim" data-close="1">
        <div class="sheet juice-sheet" role="dialog" aria-modal="true" aria-label="${esc(title)}" style="${wide ? "max-width:680px" : ""}">
          <div class="row between">
            <h2>${esc(title)}</h2>
            <button class="icon-btn juice-press" data-close="1" aria-label="Cerrar">
              <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2"><path d="M6 6l12 12M18 6L6 18"/></svg>
            </button>
          </div>
          ${hint ? `<p class="hint">${esc(hint)}</p>` : ""}
          <div class="sheet-body">${body}</div>
          ${actions && actions.length ? `<div class="row mt" style="justify-content:flex-end;gap:8px">${actions.map(a =>
            `<button class="btn ${esc(a.cls || "tonal")} juice-press" data-act="${esc(a.id)}">${esc(a.label)}</button>`).join("")}</div>` : ""}
        </div>
      </div>`;
    const scrim = root.firstElementChild;
    scrim.addEventListener("click", e => {
      if (e.target.closest("[data-close]") && !e.target.closest(".sheet [data-act]")) close();
    });
    const key = e => { if (e.key === "Escape") close(); };
    document.addEventListener("keydown", key);
    function close() {
      document.removeEventListener("keydown", key);
      root.innerHTML = "";
    }
    if (onMount) onMount(scrim, close);
    return { close, root: scrim };
  }

  function confirm(text, label = "Confirmar") {
    return new Promise(resolve => {
      let done = false;
      sheet({
        title: label,
        hint: text,
        body: "",
        actions: [
          { id: "no", label: "Cancelar", cls: "text" },
          { id: "yes", label, cls: "danger" }
        ],
        onMount(scrim, close) {
          scrim.addEventListener("click", e => {
            const b = e.target.closest("[data-act]");
            if (!b) return;
            done = true;
            close(); resolve(b.dataset.act === "yes");
          });
          const obs = new MutationObserver(() => {
            if (!document.contains(scrim) && !done) { resolve(false); obs.disconnect(); }
          });
          obs.observe(document.body, { childList: true, subtree: true });
        }
      });
    });
  }

  function progressBtn(btn, on) {
    if (!btn) return;
    if (on) {
      btn.dataset.label = btn.innerHTML;
      btn.disabled = true;
      btn.innerHTML = `<span class="spin juice-spin" aria-hidden="true"></span> ${esc(btn.dataset.busy || "Aplicando…")}`;
    } else {
      btn.disabled = false;
      if (btn.dataset.label) btn.innerHTML = btn.dataset.label;
    }
  }

  function bytes(n) {
    n = Number(n) || 0;
    const u = ["B", "KB", "MB", "GB", "TB"];
    let i = 0;
    while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
    return n.toFixed(i >= 3 ? 1 : 0) + " " + u[i];
  }

  function percent(a, b) { return b > 0 ? Math.round((a / b) * 100) : 0; }

  function debounce(fn, ms) {
    let t; return function (...a) { clearTimeout(t); t = setTimeout(() => fn.apply(this, a), ms); };
  }

  window.TBUI = { esc, $, $$, chip, stat, meter, snack, sheet, confirm, progressBtn, bytes, percent, debounce, statusClass };
})();
