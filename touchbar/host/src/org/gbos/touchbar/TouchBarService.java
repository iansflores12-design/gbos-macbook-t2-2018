package org.gbos.touchbar;

import android.app.Service;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.net.Uri;
import android.os.IBinder;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.Writer;

/**
 * Overlay de la Touch Bar: un WebView de 64dp pegado al borde inferior, no
 * enfocable, sobre la app en primer plano.
 *
 * touchbar.sh lo arranca con la URI de la barra (app, seed, theme):
 *   am start-service -n org.gbos.touchbar/.TouchBarService \
 *      -d "file:///postinstall/gbos/touchbar/index.html?app=chrome&seed=%237C4DFF&theme=dark"
 *
 * La página vive en assets/index.html (se copia al compilar), así no depende de
 * permisos sobre /postinstall. Cada toque llega por window.gbosTouchBar, se
 * escribe como una línea en files/cmd y tb-exec.sh (root) lo traduce a
 * "input keyevent" / volumen / brillo.
 */
public class TouchBarService extends Service {

    private static final String TAG = "gbos-touchbar";
    private static final int BAR_DP = 64;

    private WindowManager wm;
    private WebView web;
    private File queue;

    @Override
    public void onCreate() {
        super.onCreate();
        wm = (WindowManager) getSystemService(WINDOW_SERVICE);
        queue = new File(getFilesDir(), "cmd");
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        Uri u = intent == null ? null : intent.getData();
        String app = arg(u, "app", "desktop");
        String seed = arg(u, "seed", "");
        String theme = arg(u, "theme", "dark");

        if (web == null) {
            show(app, seed, theme);
        } else {
            update(app, seed, theme);
        }
        return START_STICKY;
    }

    /** Crea la ventana una sola vez y carga la barra. */
    private void show(final String app, String seed, String theme) {
        try {
            web = new WebView(this);
            web.setBackgroundColor(Color.TRANSPARENT);
            WebSettings s = web.getSettings();
            s.setJavaScriptEnabled(true);
            s.setAllowFileAccess(true);
            s.setMediaPlaybackRequiresUserGesture(false);
            s.setSupportZoom(false);
            web.addJavascriptInterface(new Bridge(), "gbosHostBridge");
            web.setWebViewClient(new WebViewClient() {
                @Override
                public void onPageFinished(WebView v, String url) {
                    // La barra mira window.gbosTouchBar en cada toque, así que
                    // definirlo aquí (después de cargar) es suficiente.
                    v.post(new Runnable() {
                        public void run() { hookBridge(); }
                    });
                    update(app, null, null);
                }
            });

            int height = Math.round(BAR_DP * getResources().getDisplayMetrics().density);
            WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT, height,
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                            | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                            | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                    PixelFormat.TRANSLUCENT);
            lp.gravity = Gravity.BOTTOM | Gravity.START;
            web.setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);

            wm.addView(web, lp);
            web.loadUrl("file:///android_asset/index.html?app=" + esc(app)
                    + "&seed=" + esc(seed) + "&theme=" + esc(theme));
            Log.i(TAG, "overlay " + height + "px, app=" + app);
        } catch (Throwable t) {
            // sin SYSTEM_ALERT_WINDOW el addView lanza BadTokenException
            Log.w(TAG, "no pude poner la barra: " + t);
        }
    }

    /** Empuja un cambio de perfil/color/modo en caliente, sin recargar. */
    private void update(String app, String seed, String theme) {
        if (web == null || app == null) return;
        StringBuilder js = new StringBuilder();
        if (app != null && !app.isEmpty()) js.append("TouchBar.setApp('").append(jsEsc(app)).append("');");
        if (seed != null && !seed.isEmpty()) js.append("TouchBar.setColor('").append(jsEsc(seed)).append("');");
        if (theme != null) js.append("TouchBar.setTheme(").append("dark".equals(theme)).append(");");
        if (js.length() == 0) return;
        try {
            web.evaluateJavascript(js.toString(), null);
        } catch (Throwable ignored) {
        }
    }

    /** window.gbosTouchBar + altura real de la barra (--tb-h se reescala solo). */
    private void hookBridge() {
        if (web == null) return;
        String js = "(function(){var H=window.gbosHostBridge;if(!H)return;"
                + "window.gbosTouchBar={"
                + "key:function(i){H.key(String(i))},"
                + "insertText:function(t){H.text(String(t))},"
                + "setVolume:function(v){H.volume(String(v))},"
                + "setBrightness:function(v){H.bright(String(v))},"
                + "setKeyboardBrightness:function(v){H.kbd(String(v))},"
                + "askGemini:function(p){try{return H.ask(String(p))}catch(e){return '{\"ok\":false,\"error\":\"bridge\"}'}}"
                + "media:function(o){try{H.media(JSON.stringify(o||{}))}catch(e){}}"
                + "};"
                + "var h=window.innerHeight;if(h>0){document.documentElement.style.setProperty('--tb-h',h+'px')}"
                + "})()";
        try {
            web.evaluateJavascript(js, null);
        } catch (Throwable ignored) {
        }
    }

    /** Una línea por evento; tb-exec.sh la consume como root. */
    private void queue(String line) {
        synchronized (TouchBarService.this) {
            Writer w = null;
            try {
                w = new OutputStreamWriter(new FileOutputStream(queue, true), "UTF-8");
                w.write(line.replace('\n', ' ').replace('\r', ' '));
                w.write('\n');
            } catch (Throwable t) {
                Log.w(TAG, "no pude encolar " + line + ": " + t);
            } finally {
                if (w != null) { try { w.close(); } catch (Throwable ignored) {} }
            }
        }
    }

    private static String arg(Uri u, String key, String def) {
        if (u == null) return def;
        String v = u.getQueryParameter(key);
        if (v == null) return def;
        return v.replace("%23", "#");
    }

    private static String esc(String s) {
        return s == null ? "" : s.replace("#", "%23").replace(" ", "%20");
    }

    private static String jsEsc(String s) {
        return s.replace("\\", "\\\\").replace("'", "\\'");
    }

    public class Bridge {
        @JavascriptInterface
        public void key(String id) { queue("key " + id); }

        @JavascriptInterface
        public String ask(String prompt) {
            prompt = prompt == null ? "" : prompt.replace("\n", " ").replace("\r", " ").replace("\t", " ");
            queue("gemini " + prompt);
            File out = new File("/data/local/tmp/gbos-gemini-response.json");
            for (int i = 0; i < 100; i++) {
                try { Thread.sleep(50); } catch (InterruptedException ignored) {}
                if (out.exists() && out.length() > 0) {
                    try (java.io.FileInputStream in = new java.io.FileInputStream(out)) {
                        byte[] bytes = new byte[(int) out.length()];
                        int n = in.read(bytes);
                        return new String(bytes, 0, n, "UTF-8");
                    } catch (Throwable ignored) {}
                }
            }
            return "{\"ok\":false,\"error\":\"Gemini timeout\"}";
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
    }

    @Override
    public void onDestroy() {
        if (web != null && wm != null) {
            try { wm.removeView(web); } catch (Throwable ignored) {}
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
