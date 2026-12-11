package org.gbos.toolbox;

import android.content.Context;
import android.util.Log;

import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.Writer;

/**
 * File I/O with the root daemon. state.json is written by gbos-toolboxd (API
 * keys are already masked there); commands are appended to a queue it drains.
 * Nothing here touches sysfs or starts a process, and secrets are never logged.
 */
final class Store {
    private static final String TAG = "gbos-toolbox";
    private static final String STATE = "/data/local/tmp/gbos-toolbox/state.json";
    private final File queue;

    Store(Context ctx) {
        Context base = ctx;
        try { base = ctx.createDeviceProtectedStorageContext(); } catch (Throwable ignored) {}
        queue = new File(base.getFilesDir(), "cmd");
    }

    /** Raw state text, or null when the daemon has not written one. */
    String readRaw() {
        File f = new File(STATE);
        if (!f.isFile()) return null;
        try (FileInputStream in = new FileInputStream(f)) {
            byte[] b = new byte[(int) Math.min(f.length(), 512 * 1024)];
            int n = in.read(b);
            return n > 0 ? new String(b, 0, n, "UTF-8") : null;
        } catch (Throwable t) {
            Log.w(TAG, "read state: " + t.getClass().getSimpleName());
            return null;
        }
    }

    static JSONObject parse(String raw) {
        try { return raw == null ? null : new JSONObject(raw); } catch (Throwable t) { return null; }
    }

    void send(String line) {
        String clean = line.replace('\n', ' ').replace('\r', ' ').replace('\t', ' ');
        synchronized (Store.class) {
            Writer w = null;
            try {
                w = new OutputStreamWriter(new FileOutputStream(queue, true), "UTF-8");
                w.write(clean);
                w.write('\n');
            } catch (Throwable t) {
                Log.w(TAG, "queue: " + t.getClass().getSimpleName());
            } finally {
                try { if (w != null) w.close(); } catch (Throwable ignored) {}
            }
        }
    }
}
