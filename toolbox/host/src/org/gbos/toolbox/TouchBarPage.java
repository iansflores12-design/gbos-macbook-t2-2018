package org.gbos.toolbox;

import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

/** Module 3: Touch Bar state, quick-setting pills, shortcuts and modes. */
final class TouchBarPage extends Page {
    @Override String name() { return "Touch Bar"; }

    private static String pillName(String id) {
        if ("bright".equals(id)) return "Brillo";
        if ("vol".equals(id)) return "Volumen";
        if ("kbd".equals(id)) return "Teclado";
        return id;
    }

    @Override void build(LinearLayout root, JSONObject st, final Host h) {
        final Ui u = h.ui();
        boolean connected = J.b(st, "touchbar.connected");

        LinearLayout c = u.card("Panel OLED", (int) J.n(st, "touchbar.width", 2170) + " × " + (int) J.n(st, "touchbar.height", 60) + " px, aparte de la pantalla principal.");
        LinearLayout chips = u.row();
        chips.addView(u.chip(connected ? "Conectada" : "Sin conector de pantalla", connected));
        TextView iso = u.chip("ok".equals(J.s(st, "touchbar.isolation", "ok")) ? "Aislada" : "Revisar aislamiento",
                "ok".equals(J.s(st, "touchbar.isolation", "ok")));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.leftMargin = u.dp(8);
        chips.addView(iso, lp);
        u.add(c, chips, 0);
        if (!connected) {
            u.add(c, u.hint("Este kernel no trae el controlador de pantalla de la barra (appletbdrm). Mientras tanto la barra queda en modo de teclas y estos ajustes se guardan para cuando exista."), 8);
        }
        u.add(c, u.actions(
                u.tonalBtn("Verificar", new Runnable() { public void run() { h.send("Verificando la barra", "touchbar.check"); } }),
                u.outlined("Reiniciar servicio", new Runnable() { public void run() { h.send("Reiniciando el servicio de la barra", "touchbar.restart"); } })), 12);
        root.addView(c);

        c = u.card("Modos", null);
        c.addView(u.toggle("Gemini en la barra", J.b(st, "touchbar.gemini"), new Ui.BoolCb() { public void on(boolean v) {
            h.send(v ? "Gemini activado" : "Gemini desactivado", "touchbar.gemini", "on", String.valueOf(v)); } }));
        c.addView(u.toggle("Modo táctil compacto", J.b(st, "touchbar.touch_only"), new Ui.BoolCb() { public void on(boolean v) {
            h.send(v ? "Modo compacto activado" : "Modo compacto desactivado", "touchbar.touchonly", "on", String.valueOf(v)); } }));
        u.add(c, u.t("Diseño de respaldo", 14, u.dim, true), 12);
        c.addView(u.segmented(new String[]{"Escritorio", "Otro"}, new String[]{"desktop", "otra"},
                J.s(st, "touchbar.layout", "desktop"), new Ui.StrCb() { public void on(String v) {
                    h.send("Diseño guardado", "touchbar.layout", "layout", v); } }));
        c.addView(u.hint("Se usa cuando una app no tiene diseño propio."));
        u.add(c, u.actions(u.outlined("Asignar diseño a una app", new Runnable() { public void run() {
            u.form("Diseño por app", "Asignar", new String[]{"Paquete de la app (com.ejemplo.app)", "Diseño (desktop u otra)"}, new boolean[]{false, false},
                    new Ui.FieldsCb() { public void on(String[] v) {
                        if (!v[0].isEmpty() && !v[1].isEmpty()) h.send("Diseño asignado", "touchbar.layout", "app", v[0], "layout", v[1]);
                    } });
        } })), 10);
        root.addView(c);

        c = u.card("Ajustes rápidos", "Al tocar una píldora se cierra la que estaba abierta.");
        JSONArray pills = J.a(st, "touchbar.pills");
        for (int i = 0; i < pills.length(); i++) {
            final JSONObject p = pills.optJSONObject(i);
            if (p == null) continue;
            final String id = p.optString("id");
            final TextView lab = u.t(pillName(id) + " · " + p.optInt("value") + " %", 14, u.text, true);
            u.add(c, lab, i == 0 ? 0 : 8);
            c.addView(u.slider(0, 100, p.optInt("value"), new Ui.IntCb() { public void on(int v) { lab.setText(pillName(id) + " · " + v + " %"); } },
                    new Ui.IntCb() { public void on(int v) { h.quiet("touchbar.pill", "id", id, "value", String.valueOf(v)); } }));
        }
        root.addView(c);

        c = u.card("Accesos del escritorio", "Esc queda fija a la izquierda; aquí van las mini apps.");
        JSONArray sc = J.a(st, "touchbar.shortcuts");
        if (sc.length() == 0) c.addView(u.hint("Aún no hay accesos."));
        for (int i = 0; i < sc.length(); i++) {
            final JSONObject s = sc.optJSONObject(i);
            if (s == null) continue;
            final String id = s.optString("id");
            LinearLayout row = u.col();
            row.setPadding(0, u.dp(6), 0, u.dp(6));
            row.addView(u.body(s.optString("icon") + "  " + s.optString("label")));
            row.addView(u.hint(s.optString("exec")));
            u.add(row, u.actions(
                    u.textBtn("Subir", new Runnable() { public void run() { h.quiet("touchbar.shortcut.move", "id", id, "delta", "-1"); } }),
                    u.textBtn("Bajar", new Runnable() { public void run() { h.quiet("touchbar.shortcut.move", "id", id, "delta", "1"); } }),
                    u.danger("Quitar", new Runnable() { public void run() { h.send("Acceso quitado", "touchbar.shortcut.remove", "id", id); } })), 2);
            c.addView(row);
        }
        u.add(c, u.actions(u.filled("Añadir acceso", new Runnable() { public void run() {
            u.form("Añadir acceso", "Añadir", new String[]{"Nombre", "Icono (opcional)", "Comando o app"}, new boolean[]{false, false, false},
                    new Ui.FieldsCb() { public void on(String[] v) {
                        if (v[0].isEmpty()) return;
                        h.send("Acceso añadido", "touchbar.shortcut.add", "label", v[0], "icon", v[1].isEmpty() ? "▸" : v[1], "exec", v[2]);
                    } });
        } })), 8);
        root.addView(c);
    }
}
