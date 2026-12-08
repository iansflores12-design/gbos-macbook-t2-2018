package org.gbos.touchbar;

import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.Writer;

/**
 * Cola de comandos compartida por la barra y el panel de Gemini.
 *
 * tb-exec.sh la vacía como root. Cada línea es un comando; los saltos de línea
 * se convierten en espacios porque tb-exec lee una orden por línea.
 */
final class CmdQueue {

    private static final String TAG = "gbos-touchbar";

    private CmdQueue() {
    }

    static synchronized void append(File queue, String line) {
        if (queue == null || line == null) return;
        Writer w = null;
        try {
            w = new OutputStreamWriter(new FileOutputStream(queue, true), "UTF-8");
            w.write(line.replace('\n', ' ').replace('\r', ' ').replace('\t', ' '));
            w.write('\n');
        } catch (Throwable t) {
            Log.w(TAG, "no pude encolar " + line + ": " + t);
        } finally {
            if (w != null) {
                try {
                    w.close();
                } catch (Throwable ignored) {
                }
            }
        }
    }
}
