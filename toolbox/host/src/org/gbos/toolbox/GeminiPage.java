package org.gbos.toolbox;

import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

/** Module 4: Gemini engine, model, API keys with fallback, and biometrics. */
final class GeminiPage extends Page {
    @Override String name() { return "Gemini"; }

    @Override void build(LinearLayout root, JSONObject st, final Host h) {
        final Ui u = h.ui();

        LinearLayout c = u.card("Motor", "Local, nube o híbrido. Si una clave falla se pasa a la siguiente.");
        c.addView(u.segmented(new String[]{"Nube", "Local / Nano", "Híbrido"}, new String[]{"cloud", "local", "hybrid"},
                J.s(st, "gemini.engine", "local"), new Ui.StrCb() { public void on(String v) { h.send("Motor cambiado", "gemini.engine", "engine", v); } }));
        String lastErr = J.s(st, "gemini.last_error", "");
        if (!lastErr.isEmpty()) u.add(c, u.t("Último error: " + lastErr, 13, u.error, false), 8);
        root.addView(c);

        c = u.card("Modelo activo", null);
        JSONArray models = J.a(st, "gemini.models");
        String cur = J.s(st, "gemini.model", "");
        if (models.length() == 0) c.addView(u.hint("Sin modelos configurados. Añade una clave para empezar."));
        for (int i = 0; i < models.length(); i++) {
            final String m = models.optString(i);
            boolean sel = m.equals(cur);
            TextView r = u.t((sel ? "●  " : "○  ") + m, 14, sel ? u.primary : u.text, sel);
            r.setPadding(0, u.dp(10), 0, u.dp(10));
            r.setOnClickListener(new android.view.View.OnClickListener() { public void onClick(android.view.View v) { h.send("Modelo cambiado", "gemini.model", "model", m); } });
            c.addView(r);
        }
        root.addView(c);

        c = u.card("Claves de API", "Se guardan enmascaradas; nunca aparecen completas.");
        JSONArray keys = J.a(st, "gemini.keys");
        if (keys.length() == 0) c.addView(u.hint("No hay claves."));
        for (int i = 0; i < keys.length(); i++) {
            final JSONObject k = keys.optJSONObject(i);
            if (k == null) continue;
            final String id = k.optString("id");
            LinearLayout row = u.col();
            row.setPadding(0, u.dp(8), 0, u.dp(8));
            String q = k.optString("quota", "-");
            row.addView(u.body(k.optString("masked") + "   #" + k.optInt("priority")));
            row.addView(u.hint(k.optString("status") + ("-".equals(q) || q.isEmpty() ? "" : " · cuota " + q)));
            row.addView(u.toggle("Activa", k.optBoolean("enabled"), new Ui.BoolCb() { public void on(boolean v) {
                h.quiet("gemini.key.enable", "id", id, "on", String.valueOf(v)); } }));
            row.addView(u.actions(
                    u.textBtn("Subir", new Runnable() { public void run() { h.quiet("gemini.key.move", "id", id, "delta", "-1"); } }),
                    u.textBtn("Bajar", new Runnable() { public void run() { h.quiet("gemini.key.move", "id", id, "delta", "1"); } }),
                    u.danger("Eliminar", new Runnable() { public void run() {
                        u.confirm("Eliminar clave", "Se borra del dispositivo y no se puede recuperar.", "Eliminar",
                                new Runnable() { public void run() { h.send("Clave eliminada", "gemini.key.del", "id", id); } });
                    } })));
            c.addView(row);
        }
        u.add(c, u.actions(
                u.filled("Añadir clave", new Runnable() { public void run() {
                    u.form("Añadir clave de API", "Guardar", new String[]{"Clave", "Modelo (opcional)"}, new boolean[]{true, false},
                            new Ui.FieldsCb() { public void on(String[] v) {
                                if (v[0].isEmpty()) return;
                                h.send("Clave guardada", "gemini.key.add", "secret", v[0], "model", v[1]);
                            } });
                } }),
                u.tonalBtn("Probar conexión", new Runnable() { public void run() { h.send("Probando las claves", "gemini.test"); } })), 8);
        root.addView(c);

        c = u.card("Parámetros", null);
        final double temp = J.n(st, "gemini.params.temperature", 0.2);
        final int maxTok = (int) J.n(st, "gemini.params.max_tokens", 2048);
        final TextView tl = u.t("Temperatura · " + String.format(java.util.Locale.US, "%.2f", temp), 14, u.text, true);
        c.addView(tl);
        c.addView(u.slider(0, 100, (int) Math.round(temp * 100), new Ui.IntCb() { public void on(int v) {
            tl.setText("Temperatura · " + String.format(java.util.Locale.US, "%.2f", v / 100.0)); } },
                new Ui.IntCb() { public void on(int v) {
                    h.send("Parámetros guardados", "gemini.params", "temperature", String.format(java.util.Locale.US, "%.2f", v / 100.0), "max_tokens", String.valueOf(maxTok)); } }));
        final TextView ml = u.t("Tokens máximos · " + maxTok, 14, u.text, true);
        u.add(c, ml, 8);
        c.addView(u.slider(256, 8192, maxTok, new Ui.IntCb() { public void on(int v) { ml.setText("Tokens máximos · " + v); } },
                new Ui.IntCb() { public void on(int v) {
                    h.send("Parámetros guardados", "gemini.params", "temperature", String.format(java.util.Locale.US, "%.2f", temp), "max_tokens", String.valueOf(v)); } }));
        root.addView(c);

        c = u.card("Biometría", "El PIN siempre queda como respaldo.");
        c.addView(u.kv("Touch ID", J.s(st, "biometrics.touchid", "—")));
        String why = J.s(st, "biometrics.touchid_reason", "");
        if (!why.isEmpty()) c.addView(u.hint(why));
        u.add(c, u.kv("Reconocimiento facial", J.s(st, "biometrics.face", "—") + " · " + (int) J.n(st, "biometrics.face_templates", 0) + " rostros"), 6);
        c.addView(u.kv("Pantalla de bloqueo", J.s(st, "biometrics.lockscreen", "—")));
        u.add(c, u.actions(
                u.tonalBtn("Registrar rostro", new Runnable() { public void run() { h.send("Mira a la cámara", "face.enroll", "label", "usuario"); } }),
                u.danger("Borrar rostros", new Runnable() { public void run() {
                    u.confirm("Borrar rostros", "Se eliminan los datos faciales de este equipo.", "Borrar",
                            new Runnable() { public void run() { h.send("Rostros borrados", "face.clear"); } });
                } })), 8);
        root.addView(c);
    }
}
