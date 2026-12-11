package org.gbos.toolbox;

import android.widget.LinearLayout;

import org.json.JSONArray;
import org.json.JSONObject;

/** Module 5: Android apps, their icons and the persistent icon vault. */
final class AppsPage extends Page {
    @Override String name() { return "Apps"; }

    @Override void build(LinearLayout root, JSONObject st, final Host h) {
        final Ui u = h.ui();

        LinearLayout c = u.card("Iconos", "Se guardan aparte: sobreviven a desinstalar la app y a limpiar la caché.");
        c.addView(u.toggle("Iconos con el color del sistema", J.b(st, "apps.themed"), new Ui.BoolCb() { public void on(boolean v) {
            h.send("Iconos con color " + (v ? "activados" : "desactivados"), "apps.themed", "on", String.valueOf(v)); } }));
        u.add(c, u.kv("Color", "#" + J.s(st, "apps.tint", "9E9E9E") + " (" + J.s(st, "apps.tint_source", "?") + ")"), 6);
        u.add(c, u.actions(
                u.tonalBtn("Usar el del sistema", new Runnable() { public void run() { h.send("Color del sistema", "apps.tint", "mode", "system"); } }),
                u.outlined("Color manual", new Runnable() { public void run() {
                    u.form("Color manual", "Aplicar", new String[]{"Hexadecimal, por ejemplo 7C4DFF"}, new boolean[]{false},
                            new Ui.FieldsCb() { public void on(String[] v) {
                                String x = v[0].replace("#", "");
                                if (x.matches("[0-9A-Fa-f]{6}")) h.send("Color aplicado", "apps.tint", "mode", "manual", "tint", x.toUpperCase());
                            } });
                } })), 8);
        u.add(c, u.hint("Guardados en la bóveda: " + (int) J.n(st, "apps.vault_count", 0)), 8);
        root.addView(c);

        c = u.card("Apps de Android", null);
        JSONArray apps = J.a(st, "apps.android");
        if (apps.length() == 0) c.addView(u.hint("No hay apps instaladas desde aquí."));
        for (int i = 0; i < apps.length(); i++) {
            final JSONObject a = apps.optJSONObject(i);
            if (a == null) continue;
            final String pkg = a.optString("pkg");
            final String label = a.optString("label", pkg);
            LinearLayout row = u.col();
            row.setPadding(0, u.dp(8), 0, u.dp(8));
            row.addView(u.body(label));
            row.addView(u.hint(pkg + " · " + a.optDouble("size_mb", 0) + " MB" + (a.optBoolean("running") ? " · abierta" : "")));
            LinearLayout acts = u.actions(
                    u.tonalBtn("Guardar icono", new Runnable() { public void run() { h.send("Icono guardado", "apps.icon.grab", "pkg", pkg); } }),
                    u.textBtn("Anclar", new Runnable() { public void run() { h.send("Anclada: " + label, "apps.icon.pin", "pkg", pkg, "name", label); } }),
                    u.textBtn("Tematizar", new Runnable() { public void run() { h.send("Icono tematizado", "apps.icon.theme", "pkg", pkg); } }));
            u.add(row, acts, 6);
            if (!a.optBoolean("protected")) {
                u.add(row, u.actions(u.danger("Desinstalar y conservar el icono", new Runnable() { public void run() {
                    u.confirm("Desinstalar " + label, "Se quita la app; su icono se queda en la bóveda.", "Desinstalar",
                            new Runnable() { public void run() { h.send("Desinstalando " + label, "apps.uninstall", "pkg", pkg, "keep", "1"); } });
                } })), 2);
            }
            c.addView(row);
        }
        u.add(c, u.actions(
                u.filled("Instalar APK", new Runnable() { public void run() {
                    u.form("Instalar APK", "Instalar", new String[]{"Ruta del archivo .apk"}, new boolean[]{false},
                            new Ui.FieldsCb() { public void on(String[] v) {
                                if (!v[0].isEmpty()) h.send("Instalando", "apps.install", "path", v[0]);
                            } });
                } }),
                u.outlined("Actualizar lista", new Runnable() { public void run() { h.send("Actualizando", "apps.refresh"); } })), 8);
        root.addView(c);
    }
}
