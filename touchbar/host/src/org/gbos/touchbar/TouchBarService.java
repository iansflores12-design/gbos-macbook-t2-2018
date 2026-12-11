package org.gbos.touchbar;

import android.app.KeyguardManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.UserManager;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.File;

/**
 * Overlay de la Touch Bar: un WebView de 64dp pegado al borde inferior, no
 * enfocable, sobre la app en primer plano.
 *
 * TouchBarActivity lo arranca con la URI de la barra (app, seed, theme):
 *   am start --user 10 -n org.gbos.touchbar/.TouchBarActivity \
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
    private View nativeBar;
    private GeminiPanel gemini;
    private File queue;
    private boolean locked;
    private String appName = "desktop", appSeed = "", appTheme = "dark";
    private BroadcastReceiver unlockRx;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final Runnable lockTick = new Runnable() {
        public void run() {
            boolean now = isLocked();
            if (now != locked) {
                locked = now;
                pushLock(now);
            }
            ui.postDelayed(this, 1500);
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        wm = (WindowManager) getSystemService(WINDOW_SERVICE);
        // Device-protected storage: available before the first unlock, so the
        // lock bar can run and queue events while the user is still locked.
        Context dp;
        try { dp = createDeviceProtectedStorageContext(); } catch (Throwable t) { dp = this; }
        queue = new File(dp.getFilesDir(), "cmd");
        foreground();
        locked = isLocked();
        ui.post(lockTick);
        if (!userUnlocked()) watchUnlock();
    }

    private boolean userUnlocked() {
        try {
            UserManager um = (UserManager) getSystemService(Context.USER_SERVICE);
            return um == null || um.isUserUnlocked();
        } catch (Throwable t) {
            return true;
        }
    }

    /**
     * Antes del primer desbloqueo el almacenamiento de la app (y el WebView)
     * todavía no está disponible. Se dibuja una barra nativa mínima que dice
     * dónde está el sensor; al desbloquear se cambia por la barra completa.
     */
    private void watchUnlock() {
        if (unlockRx != null) return;
        unlockRx = new BroadcastReceiver() {
            public void onReceive(Context c, Intent i) {
                if (!Intent.ACTION_USER_UNLOCKED.equals(i.getAction())) return;
                if (nativeBar != null && wm != null) {
                    try { wm.removeView(nativeBar); } catch (Throwable ignored) {}
                    nativeBar = null;
                }
                if (web == null) show(appName, appSeed, appTheme);
                else update(appName, null, null);
            }
        };
        try {
            registerReceiver(unlockRx, new IntentFilter(Intent.ACTION_USER_UNLOCKED));
        } catch (Throwable t) {
            Log.w(TAG, "watchUnlock: " + t);
        }
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private WindowManager.LayoutParams barParams() {
        WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT, dp(BAR_DP),
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                        | WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                        | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT);
        lp.gravity = Gravity.BOTTOM | Gravity.START;
        return lp;
    }

    private void showNativeLock() {
        try {
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setBackgroundColor(0xFF0B0B0D);
            row.setPadding(dp(12), 0, dp(12), 0);

            TextView title = new TextView(this);
            title.setText("Bloqueado");
            title.setTextColor(0xFFF6F6F6);
            title.setTextSize(15);
            title.setTypeface(null, Typeface.BOLD);
            row.addView(title, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

            TextView tip = new TextView(this);
            tip.setText("Touch ID · sensor en el extremo derecho →");
            tip.setTextColor(0xFFB9B9C0);
            tip.setTextSize(11);
            tip.setGravity(Gravity.CENTER_VERTICAL);
            row.addView(tip, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT));

            Button pin = new Button(this);
            pin.setText("PIN");
            pin.setAllCaps(false);
            pin.setOnClickListener(new View.OnClickListener() {
                public void onClick(View v) { openLock("unlock"); }
            });
            LinearLayout.LayoutParams pl = new LinearLayout.LayoutParams(dp(84), dp(46));
            pl.setMargins(dp(10), 0, 0, 0);
            row.addView(pin, pl);

            wm.addView(row, barParams());
            nativeBar = row;
            Log.i(TAG, "native lock bar before first unlock");
        } catch (Throwable t) {
            Log.w(TAG, "showNativeLock: " + t);
        }
    }

    private void openLock(String target) {
        try {
            Intent i = new Intent(this, LockBarActivity.class);
            i.putExtra(LockBarActivity.EXTRA_TARGET, target);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
            startActivity(i);
        } catch (Throwable t) {
            Log.w(TAG, "openLock: " + t);
        }
    }

    /** Abre el panel de Gemini encima de la barra (ventana de overlay con foco). */
    void openGemini() {
        ui.post(new Runnable() {
            public void run() {
                try {
                    if (isLocked()) {
                        Log.i(TAG, "Gemini: no se abre con el keyguard activo");
                        return;
                    }
                    if (gemini == null) gemini = new GeminiPanel(TouchBarService.this, wm, queue);
                    gemini.show();
                } catch (Throwable t) {
                    Log.w(TAG, "openGemini: " + t);
                }
            }
        });
    }

    /** El servicio tiene que ser de primer plano: lo arranca TouchBarActivity. */
    private void foreground() {
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) {
                    NotificationChannel ch = new NotificationChannel("touchbar", "Touch Bar",
                            NotificationManager.IMPORTANCE_LOW);
                    ch.setShowBadge(false);
                    nm.createNotificationChannel(ch);
                }
            }
            Notification.Builder b = Build.VERSION.SDK_INT >= 26
                    ? new Notification.Builder(this, "touchbar")
                    : new Notification.Builder(this);
            b.setSmallIcon(android.R.drawable.ic_lock_idle_lock)
                    .setContentTitle("Touch Bar")
                    .setContentText("Barra activa")
                    .setOngoing(true);
            startForeground(1, b.build());
        } catch (Throwable t) {
            Log.w(TAG, "startForeground: " + t);
        }
    }

    private boolean isLocked() {
        try {
            KeyguardManager km = (KeyguardManager) getSystemService(Context.KEYGUARD_SERVICE);
            return km != null && km.isKeyguardLocked();
        } catch (Throwable t) {
            return false;
        }
    }

    /** Avisa a la barra del bloqueo; ella consulta auth() para no inventar el sensor. */
    private void pushLock(boolean lock) {
        if (lock && gemini != null) gemini.hide();
        if (web == null) return;
        try {
            web.evaluateJavascript("if(window.TouchBar&&TouchBar.setLock){TouchBar.setLock(" + lock + ")}", null);
        } catch (Throwable ignored) {
        }
    }

    /**
     * Estado del glow de Gemini que reporta el panel (idle, ready, thinking,
     * talking, speaking, error). La barra lo refleja si expone
     * TouchBar.setGeminiState; si no, se ignora sin romper nada.
     */
    void setGeminiState(final String mode) {
        final String m = mode == null ? "idle" : mode
                .replaceAll("[^a-z]", "");
        if (web == null) return;
        ui.post(new Runnable() {
            public void run() {
                if (web == null) return;
                try {
                    web.evaluateJavascript("if(window.TouchBar&&TouchBar.setGeminiState)"
                            + "{TouchBar.setGeminiState('" + m + "')}", null);
                } catch (Throwable ignored) {
                }
            }
        });
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        Uri u = intent == null ? null : intent.getData();
        String app = arg(u, "app", "desktop");
        String seed = arg(u, "seed", "");
        String theme = arg(u, "theme", "dark");
        appName = app;
        appSeed = seed;
        appTheme = theme;

        if (!userUnlocked()) {
            if (nativeBar == null) showNativeLock();
            return START_STICKY;
        }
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
            if (nativeBar != null && wm != null) {
                try { wm.removeView(nativeBar); } catch (Throwable ignored) {}
                nativeBar = null;
            }
            web = new WebView(this);
            web.setBackgroundColor(Color.TRANSPARENT);
            WebSettings s = web.getSettings();
            s.setJavaScriptEnabled(true);
            s.setAllowFileAccess(true);
            s.setMediaPlaybackRequiresUserGesture(false);
            s.setSupportZoom(false);
            web.addJavascriptInterface(new TouchBarBridge(this, queue, null), "gbosHostBridge");
            web.setWebViewClient(new WebViewClient() {
                @Override
                public void onPageFinished(WebView v, String url) {
                    // La barra mira window.gbosTouchBar en cada toque, así que
                    // definirlo aquí (después de cargar) es suficiente.
                    v.post(new Runnable() {
                        public void run() { hookBridge(); }
                    });
                    update(app, null, null);
                    pushLock(locked);
                }
            });

            WindowManager.LayoutParams lp = barParams();
            web.setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);

            wm.addView(web, lp);
            web.loadUrl("file:///android_asset/index.html?app=" + esc(app)
                    + "&seed=" + esc(seed) + "&theme=" + esc(theme));
            Log.i(TAG, "overlay " + dp(BAR_DP) + "px, app=" + app);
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
                + "gemini:function(){try{H.gemini()}catch(e){}},"
                + "askGemini:function(p){try{return H.ask(String(p))}catch(e){return '{\"ok\":false,\"error\":\"bridge\"}'}},"
                + "unlock:function(){try{H.unlock()}catch(e){}},"
                + "auth:function(){try{return H.auth()}catch(e){return '{}'}},"
                + "enroll:function(){try{return H.enroll()}catch(e){return '{\"ok\":false}'}},"
                + "setPin:function(){try{return H.setPin()}catch(e){return '{\"ok\":false}'}},"
                + "media:function(o){try{H.media(JSON.stringify(o||{}))}catch(e){}}"
                + "};"
                + "var h=window.innerHeight;if(h>0){document.documentElement.style.setProperty('--tb-h',h+'px')}"
                + "})()";
        try {
            web.evaluateJavascript(js, null);
        } catch (Throwable ignored) {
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

    @Override
    public void onDestroy() {
        ui.removeCallbacks(lockTick);
        if (gemini != null) {
            gemini.hide();
            gemini = null;
        }
        if (unlockRx != null) {
            try { unregisterReceiver(unlockRx); } catch (Throwable ignored) {}
            unlockRx = null;
        }
        if (nativeBar != null && wm != null) {
            try { wm.removeView(nativeBar); } catch (Throwable ignored) {}
            nativeBar = null;
        }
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
