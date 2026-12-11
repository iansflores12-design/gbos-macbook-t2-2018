package org.gbos.toolbox;

import android.animation.ValueAnimator;
import android.app.AlertDialog;
import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.text.InputType;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.animation.PathInterpolator;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;

/**
 * Material 3 pieces built from platform widgets only. Colours come from the
 * system's dynamic palette so Toolbox follows the wallpaper accent and the
 * light/dark setting like Settings does. Motion is transform/opacity only.
 */
final class Ui {
    final Context c;
    final float d;
    final boolean night;
    final int bg, card, cardHigh, text, dim, primary, onPrimary, tonal, onTonal, outline, error, ok;

    interface IntCb { void on(int v); }
    interface StrCb { void on(String v); }
    interface BoolCb { void on(boolean v); }

    Ui(Context c) {
        this.c = c;
        d = c.getResources().getDisplayMetrics().density;
        night = (c.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        if (night) {
            bg = col(android.R.color.system_neutral1_900);
            card = col(android.R.color.system_neutral1_800);
            cardHigh = col(android.R.color.system_neutral1_700);
            text = col(android.R.color.system_neutral1_100);
            dim = col(android.R.color.system_neutral2_200);
            primary = col(android.R.color.system_accent1_200);
            onPrimary = col(android.R.color.system_accent1_800);
            tonal = col(android.R.color.system_accent2_700);
            onTonal = col(android.R.color.system_accent2_100);
            outline = col(android.R.color.system_neutral2_400);
            error = 0xFFF2B8B5;
            ok = col(android.R.color.system_accent3_200);
        } else {
            bg = col(android.R.color.system_neutral1_10);
            card = col(android.R.color.system_neutral1_50);
            cardHigh = col(android.R.color.system_neutral1_100);
            text = col(android.R.color.system_neutral1_900);
            dim = col(android.R.color.system_neutral2_700);
            primary = col(android.R.color.system_accent1_600);
            onPrimary = col(android.R.color.system_accent1_0);
            tonal = col(android.R.color.system_accent2_100);
            onTonal = col(android.R.color.system_accent2_900);
            outline = col(android.R.color.system_neutral2_500);
            error = 0xFFB3261E;
            ok = col(android.R.color.system_accent3_600);
        }
    }

    private int col(int id) { return c.getColor(id); }
    int dp(float v) { return Math.round(v * d); }

    // ---- motion -------------------------------------------------------

    boolean motion() { return ValueAnimator.areAnimatorsEnabled(); }

    /** Press feedback: scale down on touch, spring back on release. */
    void press(final View v) {
        v.setOnTouchListener(new View.OnTouchListener() {
            @Override public boolean onTouch(View view, MotionEvent e) {
                int a = e.getActionMasked();
                if (!motion()) return false;
                if (a == MotionEvent.ACTION_DOWN) {
                    view.animate().scaleX(0.97f).scaleY(0.97f).setDuration(120).start();
                } else if (a == MotionEvent.ACTION_UP || a == MotionEvent.ACTION_CANCEL) {
                    view.animate().scaleX(1f).scaleY(1f).setDuration(200)
                            .setInterpolator(new PathInterpolator(0.2f, 0.9f, 0.3f, 1.15f)).start();
                }
                return false;
            }
        });
    }

    /** Enter a view: fade + 8dp rise, 220 ms. */
    void enter(View v, long delayMs) {
        if (!motion()) return;
        v.setAlpha(0f);
        v.setTranslationY(dp(8));
        v.animate().alpha(1f).translationY(0f).setStartDelay(delayMs).setDuration(220)
                .setInterpolator(new PathInterpolator(0.2f, 0f, 0f, 1f)).start();
    }

    // ---- shapes -------------------------------------------------------

    GradientDrawable shape(int color, float radiusDp) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(color);
        g.setCornerRadius(dp(radiusDp));
        return g;
    }

    View ripple(View v, int fill, float radiusDp, int rippleColor) {
        GradientDrawable g = shape(fill, radiusDp);
        GradientDrawable mask = shape(0xFF000000, radiusDp);
        v.setBackground(new RippleDrawable(ColorStateList.valueOf((rippleColor & 0x00FFFFFF) | 0x33000000), g, mask));
        return v;
    }

    // ---- text ---------------------------------------------------------

    TextView t(String s, float sp, int color, boolean bold) {
        TextView v = new TextView(c);
        v.setText(s);
        v.setTextSize(sp);
        v.setTextColor(color);
        v.setTypeface(Typeface.create(bold ? "sans-serif-medium" : "sans-serif", Typeface.NORMAL));
        v.setLineSpacing(0f, 1.15f);
        return v;
    }

    TextView title(String s) { TextView v = t(s, 28, text, false); v.setPadding(0, dp(8), 0, dp(16)); return v; }
    TextView h(String s) { TextView v = t(s, 18, text, true); return v; }
    TextView body(String s) { return t(s, 14, text, false); }
    TextView hint(String s) { TextView v = t(s, 12.5f, dim, false); v.setPadding(0, dp(2), 0, 0); return v; }

    // ---- containers ---------------------------------------------------

    LinearLayout col() {
        LinearLayout l = new LinearLayout(c);
        l.setOrientation(LinearLayout.VERTICAL);
        return l;
    }

    LinearLayout row() {
        LinearLayout l = new LinearLayout(c);
        l.setOrientation(LinearLayout.HORIZONTAL);
        l.setGravity(Gravity.CENTER_VERTICAL);
        return l;
    }

    LinearLayout card(String heading, String sub) {
        LinearLayout l = col();
        l.setBackground(shape(card, 28));
        l.setPadding(dp(20), dp(18), dp(20), dp(18));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.bottomMargin = dp(12);
        l.setLayoutParams(lp);
        if (heading != null) l.addView(h(heading));
        if (sub != null) l.addView(hint(sub));
        if (heading != null) spacer(l, 12);
        return l;
    }

    void spacer(ViewGroup p, int dpv) {
        View s = new View(c);
        p.addView(s, new LinearLayout.LayoutParams(1, dp(dpv)));
    }

    void add(ViewGroup p, View v, int topDp) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.topMargin = dp(topDp);
        p.addView(v, lp);
    }

    /** Label on the left, value on the right. */
    View kv(String k, String v) {
        LinearLayout r = row();
        r.setPadding(0, dp(6), 0, dp(6));
        TextView a = t(k, 14, dim, false);
        TextView b = t(v, 14, text, true);
        b.setGravity(Gravity.END);
        r.addView(a, new LinearLayout.LayoutParams(0, -2, 1f));
        r.addView(b, new LinearLayout.LayoutParams(-2, -2));
        return r;
    }

    // ---- buttons ------------------------------------------------------

    private TextView button(String label, int fill, int fg, int ring, boolean enabled, final Runnable r) {
        TextView b = t(label, 14, fg, true);
        b.setGravity(Gravity.CENTER);
        b.setSingleLine(true);
        b.setPadding(dp(20), dp(11), dp(20), dp(11));
        b.setMinHeight(dp(44));
        GradientDrawable g = shape(fill, 100);
        if (ring != 0) g.setStroke(dp(1), ring);
        GradientDrawable mask = shape(0xFF000000, 100);
        b.setBackground(new RippleDrawable(ColorStateList.valueOf((fg & 0x00FFFFFF) | 0x33000000), g, mask));
        b.setClickable(enabled);
        b.setAlpha(enabled ? 1f : 0.38f);
        if (enabled) {
            press(b);
            b.setOnClickListener(new View.OnClickListener() { @Override public void onClick(View v) { r.run(); } });
        }
        return b;
    }

    TextView filled(String s, Runnable r) { return button(s, primary, onPrimary, 0, true, r); }
    TextView filled(String s, boolean en, Runnable r) { return button(s, primary, onPrimary, 0, en, r); }
    TextView tonalBtn(String s, Runnable r) { return button(s, tonal, onTonal, 0, true, r); }
    TextView tonalBtn(String s, boolean en, Runnable r) { return button(s, tonal, onTonal, 0, en, r); }
    TextView outlined(String s, Runnable r) { return button(s, 0x00000000, primary, outline, true, r); }
    TextView outlined(String s, boolean en, Runnable r) { return button(s, 0x00000000, primary, outline, en, r); }
    TextView textBtn(String s, Runnable r) { return button(s, 0x00000000, primary, 0, true, r); }
    TextView danger(String s, Runnable r) { return button(s, 0x00000000, error, 0, true, r); }

    /** Buttons laid out in a wrapping-friendly row. */
    LinearLayout actions(TextView... bs) {
        LinearLayout r = row();
        r.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        for (int i = 0; i < bs.length; i++) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
            if (i > 0) lp.leftMargin = dp(8);
            r.addView(bs[i], lp);
        }
        return r;
    }

    // ---- chips, switch, slider, segmented -----------------------------

    TextView chip(String s, boolean good) {
        TextView v = t(s, 12, good ? onTonal : text, true);
        v.setPadding(dp(12), dp(5), dp(12), dp(5));
        v.setBackground(shape(good ? tonal : cardHigh, 8));
        return v;
    }

    Switch toggle(String label, boolean on, final BoolCb cb) {
        Switch s = new Switch(c);
        s.setText(label);
        s.setTextSize(14);
        s.setTextColor(text);
        s.setChecked(on);
        s.setMinHeight(dp(48));
        int[][] st = {{android.R.attr.state_checked}, {}};
        s.setThumbTintList(new ColorStateList(st, new int[]{onPrimary, outline}));
        s.setTrackTintList(new ColorStateList(st, new int[]{primary, cardHigh}));
        s.setOnCheckedChangeListener(new android.widget.CompoundButton.OnCheckedChangeListener() {
            @Override public void onCheckedChanged(android.widget.CompoundButton b, boolean v) { cb.on(v); }
        });
        return s;
    }

    /** Slider reporting only when the finger lifts, so the daemon is not flooded. */
    SeekBar slider(int min, int max, int value, final IntCb live, final IntCb done) {
        final SeekBar s = new SeekBar(c);
        s.setMax(max - min);
        s.setProgress(Math.max(0, Math.min(max - min, value - min)));
        s.setProgressTintList(ColorStateList.valueOf(primary));
        s.setThumbTintList(ColorStateList.valueOf(primary));
        s.setProgressBackgroundTintList(ColorStateList.valueOf(cardHigh));
        s.setPadding(dp(8), dp(12), dp(8), dp(12));
        final int base = min;
        s.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar b, int p, boolean user) { if (live != null) live.on(p + base); }
            @Override public void onStartTrackingTouch(SeekBar b) {}
            @Override public void onStopTrackingTouch(SeekBar b) { if (done != null) done.on(b.getProgress() + base); }
        });
        return s;
    }

    /** Single-choice segmented control. */
    LinearLayout segmented(String[] labels, String[] values, String current, final StrCb cb) {
        LinearLayout r = row();
        r.setBackground(shape(cardHigh, 100));
        r.setPadding(dp(4), dp(4), dp(4), dp(4));
        for (int i = 0; i < labels.length; i++) {
            final String val = values[i];
            boolean sel = val.equals(current);
            TextView b = t(labels[i], 13, sel ? onPrimary : text, true);
            b.setGravity(Gravity.CENTER);
            b.setSingleLine(true);
            b.setPadding(dp(14), dp(10), dp(14), dp(10));
            b.setBackground(shape(sel ? primary : 0x00000000, 100));
            press(b);
            b.setOnClickListener(new View.OnClickListener() { @Override public void onClick(View v) { cb.on(val); } });
            r.addView(b, new LinearLayout.LayoutParams(0, -2, 1f));
        }
        return r;
    }

    /** Horizontal usage bar: segments are fractions that sum to at most 1. */
    View bar(float[] frac, int[] colors) {
        LinearLayout r = row();
        r.setBackground(shape(cardHigh, 100));
        r.setPadding(dp(0), 0, 0, 0);
        float used = 0;
        for (int i = 0; i < frac.length; i++) {
            float f = Math.max(0f, Math.min(1f, frac[i]));
            used += f;
            View seg = new View(c);
            seg.setBackground(shape(colors[i], 100));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(12), Math.max(f, 0.0001f));
            lp.rightMargin = dp(2);
            r.addView(seg, lp);
        }
        View rest = new View(c);
        r.addView(rest, new LinearLayout.LayoutParams(0, dp(12), Math.max(1f - used, 0.0001f)));
        return r;
    }

    // ---- dialogs ------------------------------------------------------

    void confirm(String title, String msg, String yes, final Runnable r) {
        new AlertDialog.Builder(c).setTitle(title).setMessage(msg)
                .setNegativeButton("Cancelar", null)
                .setPositiveButton(yes, new android.content.DialogInterface.OnClickListener() {
                    @Override public void onClick(android.content.DialogInterface di, int w) { r.run(); }
                }).show();
    }

    /** Dialog with labelled text fields; the callback gets the values in order. */
    interface FieldsCb { void on(String[] values); }

    void form(String title, String ok, final String[] labels, final boolean[] secret, final FieldsCb cb) {
        LinearLayout box = col();
        box.setPadding(dp(24), dp(8), dp(24), 0);
        final EditText[] fields = new EditText[labels.length];
        for (int i = 0; i < labels.length; i++) {
            EditText e = new EditText(c);
            e.setHint(labels[i]);
            e.setSingleLine(true);
            e.setInputType(secret[i]
                    ? InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD
                    : InputType.TYPE_CLASS_TEXT);
            fields[i] = e;
            box.addView(e, new LinearLayout.LayoutParams(-1, -2));
        }
        new AlertDialog.Builder(c).setTitle(title).setView(box)
                .setNegativeButton("Cancelar", null)
                .setPositiveButton(ok, new android.content.DialogInterface.OnClickListener() {
                    @Override public void onClick(android.content.DialogInterface di, int w) {
                        String[] v = new String[fields.length];
                        for (int i = 0; i < v.length; i++) v[i] = fields[i].getText().toString().trim();
                        cb.on(v);
                    }
                }).show();
    }
}
