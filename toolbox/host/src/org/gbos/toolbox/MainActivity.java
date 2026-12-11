package org.gbos.toolbox;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowInsets;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONObject;

/**
 * Toolbox with native views: no WebView, no embedded page. Colours and light/
 * dark follow the system; the state comes from the root daemon's state.json
 * and every action is one line in its command queue.
 */
public class MainActivity extends Activity implements Host {
    private static final long POLL_MS = 3000;
    private static final String KEY_PAGE = "page";

    private Ui ui;
    private Store store;
    private final Page[] pages = {new LinuxPage(), new PowerPage(), new TouchBarPage(), new GeminiPage(), new AppsPage()};
    private int current;
    private JSONObject state;
    private String lastRaw = null;
    /** When the last command was queued (ms); the page is not redrawn from older state. */
    private long pendingSince;
    private boolean touching;
    private LinearLayout content;
    private ScrollView scroll;
    private LinearLayout nav;
    private TextView snack;
    private final Handler main = new Handler(Looper.getMainLooper());

    private final Runnable poll = new Runnable() {
        @Override public void run() {
            refresh(false);
            main.postDelayed(this, POLL_MS);
        }
    };

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        ui = new Ui(this);
        store = new Store(this);
        current = b == null ? 0 : Math.max(0, Math.min(pages.length - 1, b.getInt(KEY_PAGE, 0)));
        getWindow().setStatusBarColor(ui.bg);
        getWindow().setNavigationBarColor(ui.bg);
        getWindow().getDecorView().setSystemUiVisibility(ui.night ? 0
                : View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);

        boolean wide = getResources().getConfiguration().screenWidthDp >= 600;
        FrameLayout rootFrame = new FrameLayout(this);
        rootFrame.setBackgroundColor(ui.bg);

        LinearLayout shell = new LinearLayout(this);
        shell.setOrientation(wide ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);

        nav = new LinearLayout(this);
        nav.setOrientation(wide ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
        nav.setPadding(ui.dp(12), ui.dp(wide ? 24 : 8), ui.dp(12), ui.dp(8));

        scroll = new ScrollView(this) {
            @Override public boolean dispatchTouchEvent(MotionEvent e) {
                trackTouch(e);
                return super.dispatchTouchEvent(e);
            }
        };
        content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        int pad = ui.dp(wide ? 32 : 16);
        content.setPadding(pad, ui.dp(24), pad, ui.dp(40));
        scroll.addView(content, new ViewGroup.LayoutParams(-1, -2));

        if (wide) {
            shell.addView(nav, new LinearLayout.LayoutParams(ui.dp(220), -1));
            shell.addView(scroll, new LinearLayout.LayoutParams(0, -1, 1f));
        } else {
            shell.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1f));
            shell.addView(nav, new LinearLayout.LayoutParams(-1, -2));
        }
        rootFrame.addView(shell, new FrameLayout.LayoutParams(-1, -1));

        snack = ui.t("", 14, ui.bg, false);
        snack.setBackground(ui.shape(ui.text, 12));
        snack.setPadding(ui.dp(16), ui.dp(12), ui.dp(16), ui.dp(12));
        snack.setVisibility(View.GONE);
        FrameLayout.LayoutParams sp = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        sp.bottomMargin = ui.dp(wide ? 24 : 88);
        rootFrame.addView(snack, sp);

        rootFrame.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override public WindowInsets onApplyWindowInsets(View v, WindowInsets in) {
                v.setPadding(in.getSystemWindowInsetLeft(), in.getSystemWindowInsetTop(),
                        in.getSystemWindowInsetRight(), in.getSystemWindowInsetBottom());
                return in;
            }
        });
        setContentView(rootFrame);
        buildNav();
    }

    @Override protected void onSaveInstanceState(Bundle b) {
        super.onSaveInstanceState(b);
        b.putInt(KEY_PAGE, current);
    }

    @Override protected void onResume() {
        super.onResume();
        refresh(true);
        main.postDelayed(poll, POLL_MS);
    }

    @Override protected void onPause() {
        super.onPause();
        main.removeCallbacks(poll);
    }

    private void trackTouch(MotionEvent e) {
        int a = e.getActionMasked();
        if (a == MotionEvent.ACTION_DOWN) touching = true;
        else if (a == MotionEvent.ACTION_UP || a == MotionEvent.ACTION_CANCEL) touching = false;
    }

    // ---- navigation ---------------------------------------------------

    private void buildNav() {
        nav.removeAllViews();
        boolean vertical = nav.getOrientation() == LinearLayout.VERTICAL;
        if (vertical) {
            TextView t = ui.t("Toolbox", 22, ui.text, true);
            t.setPadding(ui.dp(16), 0, 0, ui.dp(16));
            nav.addView(t);
        }
        for (int i = 0; i < pages.length; i++) {
            final int idx = i;
            boolean sel = i == current;
            TextView item = ui.t(pages[i].name(), vertical ? 15 : 13, sel ? ui.onTonal : ui.dim, true);
            item.setGravity(vertical ? Gravity.CENTER_VERTICAL | Gravity.START : Gravity.CENTER);
            item.setSingleLine(true);
            item.setPadding(ui.dp(16), ui.dp(vertical ? 14 : 10), ui.dp(16), ui.dp(vertical ? 14 : 10));
            ui.ripple(item, sel ? ui.tonal : 0x00000000, 100, ui.primary);
            ui.press(item);
            item.setOnClickListener(new View.OnClickListener() {
                @Override public void onClick(View v) { select(idx); }
            });
            LinearLayout.LayoutParams lp = vertical ? new LinearLayout.LayoutParams(-1, -2) : new LinearLayout.LayoutParams(0, -2, 1f);
            if (vertical) lp.bottomMargin = ui.dp(4);
            nav.addView(item, lp);
        }
    }

    private void select(int idx) {
        if (idx == current) return;
        current = idx;
        buildNav();
        scroll.scrollTo(0, 0);
        draw(true);
    }

    // ---- state --------------------------------------------------------

    private void refresh(boolean force) {
        String raw = store.readRaw();
        // "ts" changes every rebuild; compare the rest so an idle page is never redrawn.
        String key = raw == null ? "" : raw.replaceFirst("\"ts\":\\d+,?", "");
        JSONObject parsed = Store.parse(raw);
        if (pendingSince > 0) {
            long ts = parsed == null ? 0 : parsed.optLong("ts", 0) * 1000L;
            boolean expired = System.currentTimeMillis() - pendingSince > 10000;
            // The daemon has not rebuilt state since the tap: keep what the user set.
            if (!expired && ts + 1000 < pendingSince) return;
            pendingSince = 0;
        }
        if (!force && key.equals(lastRaw)) return;
        if (!force && (touching || inputFocused())) return;
        lastRaw = key;
        state = parsed;
        draw(false);
    }

    private boolean inputFocused() {
        return getCurrentFocus() instanceof android.widget.EditText;
    }

    private void draw(boolean animate) {
        final int keep = animate ? 0 : scroll.getScrollY();
        content.removeAllViews();
        content.addView(ui.title(pages[current].name()));
        JSONObject st = state;
        long ts = st == null ? 0 : st.optLong("ts", 0);
        boolean stale = ts > 0 && (System.currentTimeMillis() / 1000 - ts) > 90;
        if (st == null || ts == 0) {
            LinearLayout b = ui.card("El servicio de Toolbox no responde", "Los cambios quedan en cola y se aplican cuando vuelva.");
            b.addView(ui.hint("Arranca solo con el sistema (TOOLBOX=1 en gbos.cfg)."));
            content.addView(b);
            st = new JSONObject();
        } else if (stale) {
            TextView t = ui.t("Estos datos tienen más de un minuto.", 13, ui.error, true);
            t.setPadding(0, 0, 0, ui.dp(8));
            content.addView(t);
        }
        pages[current].build(content, st, this);
        if (animate) {
            for (int i = 0; i < content.getChildCount(); i++) ui.enter(content.getChildAt(i), Math.min(i, 6) * 25L);
        } else {
            scroll.post(new Runnable() { @Override public void run() { scroll.scrollTo(0, keep); } });
        }
    }

    // ---- Host ---------------------------------------------------------

    @Override public Ui ui() { return ui; }

    @Override public void quiet(String op, String... kv) {
        pendingSince = System.currentTimeMillis();
        store.send(Cmd.line(op, kv));
        store.send(Cmd.line("refresh"));
        main.postDelayed(new Runnable() { @Override public void run() { refresh(true); } }, 2500);
    }

    @Override public void send(String message, String op, String... kv) {
        quiet(op, kv);
        say(message);
    }

    private final Runnable hideSnack = new Runnable() {
        @Override public void run() {
            if (!ui.motion()) { snack.setVisibility(View.GONE); return; }
            snack.animate().alpha(0f).setDuration(160).withEndAction(new Runnable() {
                @Override public void run() { snack.setVisibility(View.GONE); }
            }).start();
        }
    };

    private void say(String m) {
        if (m == null || m.isEmpty()) return;
        main.removeCallbacks(hideSnack);
        snack.animate().cancel();
        snack.setText(m);
        snack.setVisibility(View.VISIBLE);
        snack.setAlpha(ui.motion() ? 0f : 1f);
        if (ui.motion()) snack.animate().alpha(1f).setDuration(160).start();
        main.postDelayed(hideSnack, 3200);
    }
}
