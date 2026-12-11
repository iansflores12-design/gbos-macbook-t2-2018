package org.gbos.toolbox;

import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONObject;

/** Module 2: battery, power priority, GPU choice and adaptive charging. */
final class PowerPage extends Page {
    private static final String[] CPU = {"battery", "balanced", "adaptive", "performance"};
    private static final String[] CPU_LABEL = {"Máxima batería", "Equilibrado", "Adaptable", "Potencia de CPU"};

    @Override String name() { return "Energía"; }

    @Override void build(LinearLayout root, JSONObject st, final Host h) {
        final Ui u = h.ui();

        LinearLayout c = u.card("Batería", null);
        TextView big = u.t((int) J.n(st, "power.battery", 0) + " %", 44, u.text, false);
        c.addView(big);
        LinearLayout chips = u.row();
        chips.addView(u.chip(J.b(st, "power.charging") ? "Cargando" : J.b(st, "power.ac") ? "Conectado" : "Con batería", J.b(st, "power.charging")));
        u.add(c, chips, 6);
        u.add(c, u.kv("Temperatura", (int) J.n(st, "power.temp_c", 0) + " °C"), 8);
        root.addView(c);

        c = u.card("Prioridad de energía", "El brillo de pantalla y la luz del teclado no cambian con esto.");
        c.addView(u.segmented(new String[]{"Estable", "Híbrido"}, new String[]{"steady", "hybrid"},
                J.s(st, "power.power_mode", "hybrid"), new Ui.StrCb() { public void on(String v) { h.send("Prioridad aplicada", "power.mode", "mode", v); } }));
        u.add(c, u.t("Perfil de CPU", 14, u.dim, true), 16);
        String cur = J.s(st, "power.cpu_profile", "adaptive");
        int idx = 2;
        for (int i = 0; i < CPU.length; i++) if (CPU[i].equals(cur)) idx = i;
        final TextView lab = u.t(CPU_LABEL[idx], 16, u.text, true);
        c.addView(lab);
        c.addView(u.slider(0, CPU.length - 1, idx, new Ui.IntCb() { public void on(int v) { lab.setText(CPU_LABEL[v]); } },
                new Ui.IntCb() { public void on(int v) { h.send("Perfil guardado (se aplica en el próximo arranque)", "power.cpu", "profile", CPU[v]); } }));
        c.addView(u.hint("Se aplica en el próximo arranque."));
        root.addView(c);

        c = u.card("Tarjeta gráfica", "Intel UHD 630 ahorra energía; la Radeon Pro rinde más.");
        String pref = J.s(st, "power.gpu.preference", "auto");
        c.addView(u.segmented(new String[]{"Automática", "Intel (ahorro)", "Radeon (potencia)"},
                new String[]{"auto", "igpu", "dgpu"}, pref, new Ui.StrCb() { public void on(String v) {
                    h.send("GPU cambiada. Si una app gráfica sigue abierta, ábrela de nuevo.", "gpu.set", "mode", v); } }));
        String gpus = J.s(st, "power.gpu.gpus", "");
        u.add(c, u.hint(gpus.isEmpty() ? "No se detectaron tarjetas gráficas." : "Detectadas: " + gpus.replace(";", " · ")), 8);
        c.addView(u.hint("Cambiar de GPU puede pedir reiniciar la app gráfica que la esté usando."));
        root.addView(c);

        c = u.card("Carga adaptable", "Protege la salud de la batería limitando la carga en tramos altos.");
        boolean hw = J.b(st, "power.charge.hardware");
        boolean on = "health".equals(J.s(st, "power.charge.mode", "health"));
        c.addView(u.toggle("Carga adaptable", on, new Ui.BoolCb() { public void on(boolean v) {
            h.send(v ? "Carga adaptable activada" : "Carga adaptable desactivada", "charge.set", "mode", v ? "health" : "off"); } }));
        if (!hw) {
            u.add(c, u.t("Este equipo no permite limitar la carga desde el sistema. El ajuste se guarda, pero la batería no se protegerá.", 13, u.error, false), 6);
        }
        final int limit = (int) J.n(st, "power.charge.limit", 80);
        final TextView lt = u.t("Límite: " + limit + " %", 14, u.text, true);
        u.add(c, lt, 10);
        c.addView(u.slider(50, 100, limit, new Ui.IntCb() { public void on(int v) { lt.setText("Límite: " + v + " %"); } },
                new Ui.IntCb() { public void on(int v) { h.send("Límite guardado", "charge.limit", "value", String.valueOf(v)); } }));
        boolean forced = J.b(st, "power.charge.forced");
        u.add(c, u.actions(u.tonalBtn(forced ? "Carga completa activa" : "Cargar al 100 % por 3 h", !forced,
                new Runnable() { public void run() { h.send("Carga completa durante 3 horas", "charge.full", "hours", "3"); } })), 8);
        root.addView(c);

        c = u.card("Controladores", "Sin Wi-Fi: está fuera de esta revisión.");
        String[][] d = {{"audio", "Audio"}, {"camera", "Cámara"}, {"input", "Entrada"}, {"touchbar", "Touch Bar"}, {"sep", "Touch ID (SEP)"}, {"gpu", "Gráficos"}};
        for (String[] x : d) c.addView(u.kv(x[1], J.s(st, "drivers." + x[0], "—")));
        root.addView(c);
    }
}
