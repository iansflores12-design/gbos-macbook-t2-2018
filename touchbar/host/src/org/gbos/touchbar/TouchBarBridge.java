package org.gbos.touchbar;

import android.app.Activity;
import android.app.KeyguardManager;
import android.content.Context;
import android.content.Intent;
import android.hardware.fingerprint.FingerprintManager;
import android.os.Build;
import android.provider.Settings;
import android.util.Log;
import android.webkit.JavascriptInterface;

import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;

/**
 * Puente entre la barra (WebView) y Android.
 *
 * Lo usan tanto el overlay normal como la barra de bloqueo. Las acciones que
 * necesitan una Activity (mostrar el PIN/huella nativo, abrir Ajustes) usan la
 * Activity que se pasa en el constructor; si no hay, se abre LockBarActivity.
 */
public class TouchBarBridge {

    private static final String TAG = "gbos-touchbar";

    private final Context ctx;
    private final File queue;
    private final Activity activity;

    public TouchBarBridge(Context ctx, File queue, Activity activity) {
        this.ctx = ctx;
        this.queue = queue;
        this.activity = activity;
    }

    private void queue(String line) {
        CmdQueue.append(queue, line);
    }

    @JavascriptInterface
    public void key(String id) { queue("key " + id); }

    /** Abre una app del sistema o un comando Linux desde un acceso de la barra. */
    @JavascriptInterface
    public void launch(String target) {
        if (target == null) return;
        String clean = target.replace('\n', ' ').replace('\r', ' ').trim();
        if (!clean.isEmpty()) queue("launch " + clean);
    }

    @JavascriptInterface
    public void text(String t) { queue("text " + t); }

    @JavascriptInterface
    public void volume(String v) { queue("vol " + v); }

    @JavascriptInterface
    public void bright(String v) { queue("bright " + v); }

    @JavascriptInterface
    public void kbd(String v) { queue("kbd " + v); }

    @JavascriptInterface
    public void media(String json) {
        String action = "toggle";
        String pos = "";
        if (json != null) {
            int i = json.indexOf("\"action\":\"");
            if (i >= 0) {
                int j = json.indexOf('"', i + 10);
                if (j > i) action = json.substring(i + 10, j);
            }
            int p = json.indexOf("\"pos\":");
            if (p >= 0) {
                int q = p + 6;
                int e = q;
                while (e < json.length() && (Character.isDigit(json.charAt(e)) || json.charAt(e) == '.')) e++;
                pos = json.substring(q, e);
            }
        }
        queue(("media " + action + " " + pos).trim());
    }

    /**
     * Pregunta síncrona (bloquea el hilo de JavaScript). La barra nueva usa
     * gemini() y su panel; esto queda para páginas de terceros que llamen a
     * askGemini y acepten esperar.
     */
    @JavascriptInterface
    public String ask(String prompt) {
        prompt = prompt == null ? "" : prompt.replace("\n", " ").replace("\r", " ").replace("\t", " ");
        if (prompt.trim().isEmpty()) return "{\"ok\":false,\"error\":\"Prompt vacío\"}";
        String id = Long.toString(System.currentTimeMillis(), 36)
                + Integer.toString((int) (Math.random() * 0x7FFFFFF), 36);
        queue("ask " + id + " " + prompt);
        File ext = null;
        try { ext = ctx.getExternalFilesDir("gemini"); } catch (Throwable ignored) {}
        File tmp = new File("/data/local/tmp/gbos-gemini/" + id + ".json");
        File out = new File(ext == null ? new File("/data/local/tmp/gbos-gemini") : ext, id + ".json");
        for (int i = 0; i < 250; i++) {
            try { Thread.sleep(200); } catch (InterruptedException ignored) {}
            File f = out.exists() ? out : (tmp.exists() ? tmp : null);
            if (f != null && f.length() > 0) {
                try (FileInputStream in = new FileInputStream(f)) {
                    byte[] bytes = new byte[(int) f.length()];
                    int n = in.read(bytes);
                    if (n > 0) return new String(bytes, 0, n, "UTF-8");
                } catch (Throwable ignored) {}
            }
        }
        return "{\"ok\":false,\"error\":\"Gemini timeout\"}";
    }

    /** Abre el panel de Gemini (pregunta libre y acciones de resumen/corrección). */
    @JavascriptInterface
    public void gemini() {
        try {
            if (ctx instanceof TouchBarService) {
                ((TouchBarService) ctx).openGemini();
            } else {
                Log.w(TAG, "gemini: el contexto no es TouchBarService");
            }
        } catch (Throwable t) {
            Log.w(TAG, "gemini: " + t);
        }
    }

    /** Pide el PIN/huella nativo de Android (bouncer del keyguard). */
    @JavascriptInterface
    public void unlock() {
        if (activity != null) {
            dismissKeyguard(activity, null);
            return;
        }
        try {
            Intent i = new Intent(ctx, LockBarActivity.class);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
            ctx.startActivity(i);
        } catch (Throwable t) {
            Log.w(TAG, "unlock: " + t);
        }
    }

    /** Estado real del bloqueo y de la huella; la barra lo usa para no mentir. */
    @JavascriptInterface
    public String auth() {
        boolean locked = false, secure = false, hardware = false, enrolled = false;
        try {
            KeyguardManager km = (KeyguardManager) ctx.getSystemService(Context.KEYGUARD_SERVICE);
            if (km != null) {
                locked = km.isKeyguardLocked();
                secure = km.isDeviceSecure();
            }
            FingerprintManager fm = (FingerprintManager) ctx.getSystemService(Context.FINGERPRINT_SERVICE);
            if (fm != null) {
                hardware = fm.isHardwareDetected();
                enrolled = fm.hasEnrolledFingerprints();
            }
        } catch (Throwable t) {
            Log.w(TAG, "auth: " + t);
        }
        JSONObject o = new JSONObject();
        try {
            o.put("locked", locked);
            o.put("secure", secure);
            o.put("hardware", hardware);
            o.put("enrolled", enrolled);
        } catch (Throwable ignored) {}
        return o.toString();
    }

    /** Abre el alta de huella del sistema; solo si hay hardware real. */
    @JavascriptInterface
    public String enroll() {
        FingerprintManager fm = (FingerprintManager) ctx.getSystemService(Context.FINGERPRINT_SERVICE);
        if (fm == null || !fm.isHardwareDetected()) {
            return "{\"ok\":false,\"error\":\"sensor\"}";
        }
        Intent i = new Intent("android.settings.FINGERPRINT_ENROLL");
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        return openIntent(i, "enroll");
    }

    /** Abre Ajustes > Seguridad para crear el PIN (primer paso de Touch ID). */
    @JavascriptInterface
    public String setPin() {
        Intent i = new Intent(Settings.ACTION_SECURITY_SETTINGS);
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        return openIntent(i, "pin");
    }

    private String openIntent(final Intent i, final String target) {
        try {
            if (isLocked()) {
                // En el bloqueo primero se quita el keyguard (PIN/huella); después
                // se abre Ajustes. Sin Activity usamos LockBarActivity como puente.
                if (activity != null) {
                    dismissKeyguard(activity, new Runnable() {
                        public void run() {
                            try { ctx.startActivity(i); } catch (Throwable t) { Log.w(TAG, "openIntent: " + t); }
                        }
                    });
                } else {
                    Intent bridge = new Intent(ctx, LockBarActivity.class);
                    bridge.putExtra(LockBarActivity.EXTRA_TARGET, target);
                    bridge.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
                    ctx.startActivity(bridge);
                }
            } else {
                ctx.startActivity(i);
            }
            return "{\"ok\":true}";
        } catch (Throwable t) {
            Log.w(TAG, "openIntent: " + t);
            return "{\"ok\":false,\"error\":\"intent\"}";
        }
    }

    private boolean isLocked() {
        try {
            KeyguardManager km = (KeyguardManager) ctx.getSystemService(Context.KEYGUARD_SERVICE);
            return km != null && km.isKeyguardLocked();
        } catch (Throwable t) {
            return false;
        }
    }

    private void dismissKeyguard(final Activity a, final Runnable after) {
        if (Build.VERSION.SDK_INT < 26) {
            if (after != null) a.runOnUiThread(after);
            return;
        }
        final KeyguardManager km = (KeyguardManager) a.getSystemService(Context.KEYGUARD_SERVICE);
        if (km == null) {
            if (after != null) a.runOnUiThread(after);
            return;
        }
        a.runOnUiThread(new Runnable() {
            public void run() {
                try {
                    km.requestDismissKeyguard(a, new KeyguardManager.KeyguardDismissCallback() {
                        @Override public void onDismissSucceeded() {
                            if (after != null) a.runOnUiThread(after);
                        }
                        @Override public void onDismissCancelled() {}
                        @Override public void onDismissError() {}
                    });
                } catch (Throwable t) {
                    Log.w(TAG, "dismissKeyguard: " + t);
                    if (after != null) a.runOnUiThread(after);
                }
            }
        });
    }
}
