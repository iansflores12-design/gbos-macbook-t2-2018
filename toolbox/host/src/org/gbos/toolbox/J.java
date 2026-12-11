package org.gbos.toolbox;

import org.json.JSONArray;
import org.json.JSONObject;

/** Dotted-path reads on the daemon's state.json ("power.gpu.preference"). Never throws. */
final class J {
    private J() {}

    static JSONObject o(JSONObject r, String path) {
        JSONObject cur = r;
        if (cur == null) return new JSONObject();
        for (String k : path.split("\\.")) {
            JSONObject n = cur.optJSONObject(k);
            if (n == null) return new JSONObject();
            cur = n;
        }
        return cur;
    }

    private static Object raw(JSONObject r, String path) {
        int i = path.lastIndexOf('.');
        JSONObject p = i < 0 ? r : o(r, path.substring(0, i));
        String k = i < 0 ? path : path.substring(i + 1);
        return p == null || !p.has(k) || p.isNull(k) ? null : p.opt(k);
    }

    static String s(JSONObject r, String path, String def) {
        Object v = raw(r, path);
        return v == null ? def : String.valueOf(v);
    }

    static boolean b(JSONObject r, String path) {
        Object v = raw(r, path);
        return v instanceof Boolean ? (Boolean) v : v != null && "true".equals(String.valueOf(v));
    }

    static double n(JSONObject r, String path, double def) {
        Object v = raw(r, path);
        if (v instanceof Number) return ((Number) v).doubleValue();
        try { return v == null ? def : Double.parseDouble(String.valueOf(v)); } catch (NumberFormatException e) { return def; }
    }

    static JSONArray a(JSONObject r, String path) {
        int i = path.lastIndexOf('.');
        JSONObject p = i < 0 ? r : o(r, path.substring(0, i));
        JSONArray a = p == null ? null : p.optJSONArray(i < 0 ? path : path.substring(i + 1));
        return a == null ? new JSONArray() : a;
    }
}
