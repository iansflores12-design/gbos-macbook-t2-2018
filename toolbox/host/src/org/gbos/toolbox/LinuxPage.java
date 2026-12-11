package org.gbos.toolbox;

import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

/** Module 1: Linux subsystem, storage, apps, icons, shared folders, updates. */
final class LinuxPage extends Page {
    @Override String name() { return "Linux"; }

    @Override void build(LinearLayout root, JSONObject st, final Host h) {
        final Ui u = h.ui();
        boolean installed = J.b(st, "linux.installed");
        boolean running = J.b(st, "linux.running");

        LinearLayout c = u.card("Subsistema Linux", "Entorno nativo, sin segundo kernel.");
        LinearLayout chips = u.row();
        chips.addView(u.chip(installed ? "Instalado" : "No instalado", installed));
        TextView r = u.chip(running ? "En ejecución" : "Detenido", running);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.leftMargin = u.dp(8);
        chips.addView(r, lp);
        u.add(c, chips, 0);
        u.add(c, u.kv("Versión", J.s(st, "linux.version", "—").isEmpty() ? "—" : J.s(st, "linux.version", "—")), 8);
        c.addView(u.kv("Kernel", J.s(st, "linux.kernel", "—")));
        c.addView(u.kv("Arquitectura", J.s(st, "linux.arch", "—")));
        c.addView(u.kv("Tiempo activo", J.s(st, "linux.uptime", "—")));
        c.addView(u.kv("Paquetes", J.s(st, "linux.packages", "0")));
        c.addView(u.kv("Salud", J.s(st, "linux.health", "—")));
        u.spacer(c, 12);
        c.addView(u.actions(
                u.filled("Iniciar", !running && installed, new Runnable() { public void run() { h.send("Iniciando Linux", "linux.start"); } }),
                u.tonalBtn("Reiniciar", running, new Runnable() { public void run() { h.send("Reiniciando Linux", "linux.restart"); } }),
                u.outlined("Detener", running, new Runnable() { public void run() { h.send("Deteniendo Linux", "linux.stop"); } })));
        u.add(c, u.actions(u.textBtn("Verificar estado", new Runnable() { public void run() { h.send("Verificando", "linux.health"); } })), 4);
        root.addView(c);

        double total = J.n(st, "linux.storage.total_gb", 0);
        double used = J.n(st, "linux.storage.used_gb", 0);
        double free = J.n(st, "linux.storage.free_gb", 0);
        double lin = J.n(st, "linux.storage.linux_gb", 0);
        c = u.card("Almacenamiento", null);
        if (total > 0) {
            float other = (float) Math.max(0, (used - lin) / total);
            c.addView(u.bar(new float[]{(float) (lin / total), other}, new int[]{u.primary, u.outline}));
            u.spacer(c, 8);
        }
        c.addView(u.kv("Capacidad total", fmt(total)));
        c.addView(u.kv("Usado por Linux", fmt(lin)));
        c.addView(u.kv("Usado en total", fmt(used)));
        c.addView(u.kv("Libre", fmt(free)));
        if (J.b(st, "linux.storage.warn")) {
            TextView w = u.t("Queda poco espacio libre. Libera espacio antes de instalar más apps.", 13, u.error, true);
            u.add(c, w, 8);
        }
        root.addView(c);

        c = u.card("Aplicaciones Linux", "Instala AppImage o .deb y ánclalas al escritorio, dock y Launchpad.");
        JSONArray apps = J.a(st, "linux.apps");
        if (apps.length() == 0) c.addView(u.hint("Todavía no hay aplicaciones instaladas."));
        for (int i = 0; i < apps.length(); i++) {
            final JSONObject a = apps.optJSONObject(i);
            if (a == null) continue;
            final String nm = a.optString("name");
            LinearLayout row = u.col();
            row.setPadding(0, u.dp(8), 0, u.dp(8));
            row.addView(u.body(nm));
            row.addView(u.hint(a.optString("exec")));
            u.add(row, u.actions(
                    u.tonalBtn("Anclar", new Runnable() { public void run() { h.send("Anclada: " + nm, "icon.pin", "name", nm); } }),
                    u.danger("Desinstalar", new Runnable() { public void run() {
                        u.confirm("Desinstalar " + nm, "Se quitará la app de Linux; tus archivos no se tocan.", "Desinstalar",
                                new Runnable() { public void run() { h.send("Desinstalando " + nm, "linux.uninstall", "name", nm); } });
                    } })), 6);
            c.addView(row);
        }
        u.add(c, u.actions(u.filled("Instalar paquete o AppImage", new Runnable() { public void run() {
            u.form("Instalar en Linux", "Instalar", new String[]{"Ruta del .AppImage o .deb"}, new boolean[]{false},
                    new Ui.FieldsCb() { public void on(String[] v) {
                        if (!v[0].isEmpty()) h.send("Instalando", "linux.install", "path", v[0]);
                    } });
        } })), 8);
        root.addView(c);

        c = u.card("Iconos personalizados", "PNG, SVG, ICO o WebP. Se guardan donde las actualizaciones no los borran.");
        JSONArray icons = J.a(st, "linux.icons");
        if (icons.length() == 0) c.addView(u.hint("Sin iconos importados."));
        for (int i = 0; i < icons.length(); i++) {
            JSONObject ic = icons.optJSONObject(i);
            if (ic != null) c.addView(u.kv(ic.optString("name"), ic.optString("file")));
        }
        u.add(c, u.actions(u.tonalBtn("Importar icono", new Runnable() { public void run() {
            u.form("Importar icono", "Importar", new String[]{"Ruta del archivo", "Nombre de la app"}, new boolean[]{false, false},
                    new Ui.FieldsCb() { public void on(String[] v) {
                        if (!v[0].isEmpty() && !v[1].isEmpty()) h.send("Icono importado", "icon.import", "path", v[0], "name", v[1]);
                    } });
        } })), 8);
        root.addView(c);

        c = u.card("Archivos compartidos con Android", "Download, Documents, Pictures, Music y Videos se ven desde los dos lados.");
        boolean mounted = J.b(st, "bridge.mounted");
        c.addView(u.chip(mounted ? "Compartido" : "Aún sin comprobar", mounted));
        if (mounted) u.add(c, u.hint(J.s(st, "bridge.linux", "")), 8);
        root.addView(c);

        c = u.card("Actualizaciones independientes", "Android y Linux se actualizan por separado.");
        c.addView(u.kv("Android", J.s(st, "updates.android", "—")));
        c.addView(u.kv("Linux", J.s(st, "updates.linux", "—")));
        u.add(c, u.actions(u.outlined("Aplicar actualización de Linux", new Runnable() { public void run() {
            u.confirm("Actualizar Linux", "Se detienen las apps Linux abiertas. Tus archivos y ajustes se conservan.", "Actualizar",
                    new Runnable() { public void run() { h.send("Actualizando Linux", "updates.apply"); } });
        } })), 8);
        root.addView(c);
    }

    private static String fmt(double gb) {
        return gb <= 0 ? "—" : String.format(java.util.Locale.US, "%.1f GB", gb);
    }
}
