package org.gbos.touchbar;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.text.TextUtils;
import android.util.Log;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;

/**
 * Panel de Gemini de la Touch Bar.
 *
 * Es una ventana de overlay aparte (no una Activity) para que el teclado pueda
 * aparecer sin depender de los límites de "background activity start". El
 * servicio ya tiene SYSTEM_ALERT_WINDOW y el panel pide foco solo mientras está
 * abierto.
 *
 * La clave NO vive aquí: tb-exec.sh (root) ejecuta gbos-gemini dentro de Linux
 * Toolbox, que lee ~/.config/gbos-gemini/config.json. Este panel solo escribe
 * la pregunta en la cola y espera el JSON de respuesta.
 */
final class GeminiPanel {

    private static final String TAG = "gbos-touchbar";
    private static final long TIMEOUT_MS = 90000;
    private static final long POLL_MS = 400;
    private static final int BG = 0xF21B1A1F;
    private static final int CARD = 0xFF141318;
    private static final int ACCENT = 0xFF7C4DFF;
    private static final int TEXT = 0xFFF1EEF7;
    private static final int MUTED = 0xFFA8A2B4;

    private final Context ctx;
    private final WindowManager wm;
    private final File queue;
    private final Handler ui = new Handler(Looper.getMainLooper());

    private View root;
    private EditText input;
    private TextView status;
    private TextView answer;
    private ScrollView answerScroll;
    private Button copy;
    private Button config;
    private Button send;

    private volatile boolean cancelled;
    private volatile String currentId;
    private Thread worker;

    GeminiPanel(Context ctx, WindowManager wm, File queue) {
        this.ctx = ctx;
        this.wm = wm;
        this.queue = queue;
    }

    boolean isOpen() {
        return root != null;
    }

    void show() {
        if (root != null) {
            focusInput();
            return;
        }
        try {
            root = build();
            WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.WRAP_CONTENT,
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                            | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                            | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                    android.graphics.PixelFormat.TRANSLUCENT);
            lp.gravity = Gravity.TOP | Gravity.CENTER_HORIZONTAL;
            lp.y = dp(24);
            // El teclado empuja/recorta la ventana; la tarjeta está arriba para
            // que el IME nunca la tape.
            lp.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
                    | WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE;
            wm.addView(root, lp);
            focusInput();
            Log.i(TAG, "panel Gemini abierto");
        } catch (Throwable t) {
            Log.w(TAG, "no pude abrir Gemini: " + t);
            root = null;
            toast("No se pudo abrir el panel de Gemini");
        }
    }

    void hide() {
        cancelled = true;
        currentId = null;
        hideKeyboard();
        if (root != null && wm != null) {
            try {
                wm.removeView(root);
            } catch (Throwable ignored) {
            }
        }
        root = null;
        input = null;
        status = null;
        answer = null;
        answerScroll = null;
        copy = null;
        config = null;
        send = null;
    }

    private View build() {
        LinearLayout card = new LinearLayout(ctx);
        card.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(BG);
        bg.setCornerRadius(dp(18));
        bg.setStroke(dp(1), 0x33FFFFFF);
        card.setBackground(bg);
        card.setPadding(dp(18), dp(14), dp(18), dp(12));

        // cabecera
        LinearLayout head = row();
        TextView title = new TextView(ctx);
        title.setText("Gemini");
        title.setTextColor(TEXT);
        title.setTextSize(17);
        title.setTypeface(null, android.graphics.Typeface.BOLD);
        head.addView(title);
        TextView sub = new TextView(ctx);
        sub.setText("nube · tu clave");
        sub.setTextColor(MUTED);
        sub.setTextSize(10);
        sub.setPadding(dp(8), 0, 0, 0);
        head.addView(sub);
        View spacer = new View(ctx);
        head.addView(spacer, new LinearLayout.LayoutParams(0, 1, 1f));
        TextView close = new TextView(ctx);
        close.setText("×");
        close.setTextColor(MUTED);
        close.setTextSize(24);
        close.setGravity(Gravity.CENTER);
        close.setPadding(dp(10), 0, dp(4), 0);
        close.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                hide();
            }
        });
        head.addView(close);
        card.addView(head);

        // entrada
        input = new EditText(ctx);
        input.setHint("Pregunta, pega un texto o dicta…");
        input.setHintTextColor(0xFF777184);
        input.setTextColor(TEXT);
        input.setTextSize(14);
        input.setMinLines(2);
        input.setMaxLines(5);
        input.setGravity(Gravity.TOP | Gravity.START);
        input.setInputType(InputType.TYPE_CLASS_TEXT
                | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        input.setImeOptions(EditorInfo.IME_ACTION_NONE);
        GradientDrawable ib = new GradientDrawable();
        ib.setColor(CARD);
        ib.setCornerRadius(dp(12));
        ib.setStroke(dp(1), 0x33FFFFFF);
        input.setBackground(ib);
        input.setPadding(dp(12), dp(10), dp(12), dp(10));
        LinearLayout.LayoutParams il = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        il.topMargin = dp(10);
        card.addView(input, il);

        // acciones rápidas (las funciones de Gemini Nano, ahora en la nube)
        HorizontalScrollView hs = new HorizontalScrollView(ctx);
        hs.setHorizontalScrollBarEnabled(false);
        LinearLayout chips = row();
        chips.setPadding(0, dp(8), 0, 0);
        chips.addView(chip("Resumir", "resumir"));
        chips.addView(chip("Corregir", "corregir"));
        chips.addView(chip("Redactar", "redactar"));
        chips.addView(chip("Traducir", "traducir"));
        chips.addView(chip("Explicar", "explicar"));
        hs.addView(chips);
        card.addView(hs);

        // estado + enviar
        LinearLayout sendRow = new LinearLayout(ctx);
        sendRow.setOrientation(LinearLayout.HORIZONTAL);
        sendRow.setGravity(Gravity.CENTER_VERTICAL);
        sendRow.setPadding(0, dp(8), 0, 0);
        status = new TextView(ctx);
        status.setText("");
        status.setTextColor(MUTED);
        status.setTextSize(11);
        sendRow.addView(status, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        send = new Button(ctx);
        send.setText("Enviar");
        send.setAllCaps(false);
        send.setTextSize(13);
        send.setTextColor(Color.WHITE);
        GradientDrawable sb = new GradientDrawable();
        sb.setColor(ACCENT);
        sb.setCornerRadius(dp(20));
        send.setBackground(sb);
        send.setPadding(dp(18), 0, dp(18), 0);
        send.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                String p = input == null ? "" : input.getText().toString().trim();
                if (TextUtils.isEmpty(p)) {
                    setStatus("Escribe una pregunta o usa una acción");
                    focusInput();
                    return;
                }
                ask(p);
            }
        });
        sendRow.addView(send, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(40)));
        card.addView(sendRow);

        // respuesta
        answerScroll = new ScrollView(ctx);
        answerScroll.setVisibility(View.GONE);
        answer = new TextView(ctx);
        answer.setTextColor(TEXT);
        answer.setTextSize(13);
        answer.setTextIsSelectable(true);
        GradientDrawable ab = new GradientDrawable();
        ab.setColor(CARD);
        ab.setCornerRadius(dp(12));
        answer.setBackground(ab);
        answer.setPadding(dp(12), dp(10), dp(12), dp(10));
        answerScroll.addView(answer);
        LinearLayout.LayoutParams al = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0);
        al.topMargin = dp(8);
        card.addView(answerScroll, al);

        // pie
        LinearLayout foot = row();
        foot.setPadding(0, dp(8), 0, 0);
        copy = smallButton("Copiar");
        copy.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                if (answer == null) return;
                copyToClipboard(answer.getText().toString());
                toast("Copiado al portapapeles");
            }
        });
        copy.setVisibility(View.GONE);
        foot.addView(copy);
        config = smallButton("Abrir Linux Toolbox");
        config.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                openLinuxToolbox();
            }
        });
        config.setVisibility(View.GONE);
        foot.addView(config);
        View fspacer = new View(ctx);
        foot.addView(fspacer, new LinearLayout.LayoutParams(0, 1, 1f));
        Button done = smallButton("Cerrar");
        done.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                hide();
            }
        });
        foot.addView(done);
        card.addView(foot);

        LinearLayout shell = new LinearLayout(ctx);
        shell.setOrientation(LinearLayout.VERTICAL);
        shell.setPadding(dp(8), dp(4), dp(8), dp(4));
        shell.addView(card, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        return shell;
    }

    private LinearLayout row() {
        LinearLayout l = new LinearLayout(ctx);
        l.setOrientation(LinearLayout.HORIZONTAL);
        l.setGravity(Gravity.CENTER_VERTICAL);
        return l;
    }

    private TextView chip(final String label, final String kind) {
        TextView b = new TextView(ctx);
        b.setText(label);
        b.setTextColor(0xFFE7E2F3);
        b.setTextSize(12);
        b.setGravity(Gravity.CENTER);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(0xFF2A2733);
        bg.setCornerRadius(dp(16));
        b.setBackground(bg);
        b.setPadding(dp(13), dp(7), dp(13), dp(7));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.rightMargin = dp(6);
        b.setLayoutParams(lp);
        b.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                runAction(kind, label);
            }
        });
        return b;
    }

    private Button smallButton(String text) {
        Button b = new Button(ctx);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextSize(12);
        b.setTextColor(TEXT);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(0xFF2A2733);
        bg.setCornerRadius(dp(16));
        b.setBackground(bg);
        b.setPadding(dp(14), 0, dp(14), 0);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(38));
        lp.rightMargin = dp(6);
        b.setLayoutParams(lp);
        return b;
    }

    private void runAction(String kind, String label) {
        String typed = input == null ? "" : input.getText().toString().trim();
        String clip = clipboard().trim();
        String body = typed;
        if (body.isEmpty()) body = clip;
        if (body.isEmpty()) {
            setStatus("Pega o escribe un texto para " + label.toLowerCase());
            focusInput();
            return;
        }
        String prompt;
        if ("resumir".equals(kind)) {
            prompt = "Resume el siguiente texto en español, en viñetas breves y sin inventar datos:\n\n" + body;
        } else if ("corregir".equals(kind)) {
            prompt = "Corrige la ortografía y la gramática del siguiente texto. Devuelve solo el texto corregido, sin comentarios:\n\n" + body;
        } else if ("redactar".equals(kind)) {
            prompt = "Redacta en español, con un tono claro y natural, lo siguiente:\n\n" + body;
        } else if ("traducir".equals(kind)) {
            prompt = "Traduce el siguiente texto al inglés si está en español, o al español si ya está en inglés. Devuelve solo la traducción:\n\n" + body;
        } else {
            prompt = "Explica el siguiente texto en español, en términos sencillos y en pocas frases:\n\n" + body;
        }
        ask(prompt);
    }

    private void ask(final String prompt) {
        if (currentId != null) {
            setStatus("Espera la respuesta anterior…");
            return;
        }
        final String id = Long.toString(System.currentTimeMillis(), 36)
                + Integer.toString((int) (Math.random() * 0x7FFFFFF), 36);
        currentId = id;
        cancelled = false;
        if (answerScroll != null) answerScroll.setVisibility(View.GONE);
        if (copy != null) copy.setVisibility(View.GONE);
        if (config != null) config.setVisibility(View.GONE);
        if (send != null) send.setEnabled(false);
        setStatus("Pensando… se envía a Google con tu clave");

        CmdQueue.append(queue, "ask " + id + " " + prompt);

        worker = new Thread(new Runnable() {
            public void run() {
                poll(id);
            }
        }, "gbos-gemini");
        worker.start();
    }

    private void poll(String id) {
        long until = System.currentTimeMillis() + TIMEOUT_MS;
        String last = null;
        while (!cancelled && System.currentTimeMillis() < until) {
            File f = responseFile(id);
            if (f != null && f.exists() && f.length() > 0) {
                String raw = read(f);
                if (!TextUtils.isEmpty(raw)) {
                    last = raw;
                    try {
                        final JSONObject o = new JSONObject(raw);
                        final String text = o.optString("text", "");
                        final String error = o.optString("error", "");
                        if (o.optBoolean("ok", false) && !TextUtils.isEmpty(text)) {
                            if (!cancelled) {
                                ui.post(new Runnable() {
                                    public void run() {
                                        done();
                                        showAnswer(text);
                                    }
                                });
                            }
                            return;
                        }
                        if (!TextUtils.isEmpty(error)) {
                            if (!cancelled) {
                                ui.post(new Runnable() {
                                    public void run() {
                                        done();
                                        showError(error, o.optString("where", ""));
                                    }
                                });
                            }
                            return;
                        }
                    } catch (Throwable t) {
                        // archivo a medio escribir: se reintenta
                    }
                }
            }
            try {
                Thread.sleep(POLL_MS);
            } catch (InterruptedException e) {
                return;
            }
        }
        if (!cancelled) {
            final String detail = last == null ? "sin respuesta" : last;
            ui.post(new Runnable() {
                public void run() {
                    done();
                    showError("Gemini no respondió: " + detail, "");
                }
            });
        }
    }

    private File responseFile(String id) {
        File ext = ctx.getExternalFilesDir("gemini");
        if (ext != null) {
            File f = new File(ext, id + ".json");
            if (f.exists()) return f;
        }
        File tmp = new File("/data/local/tmp/gbos-gemini/" + id + ".json");
        return tmp;
    }

    private void done() {
        currentId = null;
        if (send != null) send.setEnabled(true);
    }

    private void showAnswer(String text) {
        if (answer == null || answerScroll == null) return;
        answer.setText(text);
        answerScroll.setVisibility(View.VISIBLE);
        LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) answerScroll.getLayoutParams();
        lp.height = dp(210);
        answerScroll.setLayoutParams(lp);
        if (copy != null) copy.setVisibility(View.VISIBLE);
        setStatus("Respuesta lista · toca Copiar y pégala donde quieras");
    }

    private void showError(String error, String where) {
        if (answer == null || answerScroll == null) return;
        String lower = error.toLowerCase();
        answer.setText(error);
        answerScroll.setVisibility(View.VISIBLE);
        LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) answerScroll.getLayoutParams();
        lp.height = dp(120);
        answerScroll.setLayoutParams(lp);
        if (lower.contains("no api key") || lower.contains("no hay api") || lower.contains("api key")) {
            setStatus("Falta la clave. En Linux Toolbox ejecuta: gbos-gemini-set-key");
            if (config != null) config.setVisibility(View.VISIBLE);
        } else if (lower.contains("linux") || lower.contains("toolbox") || lower.contains("container")) {
            setStatus("Linux Toolbox no responde. Ábrelo y vuelve a intentar.");
            if (config != null) config.setVisibility(View.VISIBLE);
        } else {
            setStatus(error.length() > 120 ? error.substring(0, 120) : error);
        }
        if (!TextUtils.isEmpty(where)) {
            answer.append("\n\nConfig: " + where);
        }
    }

    private void setStatus(String s) {
        if (status != null) status.setText(s);
    }

    private String clipboard() {
        try {
            ClipboardManager cm = (ClipboardManager) ctx.getSystemService(Context.CLIPBOARD_SERVICE);
            if (cm == null || !cm.hasPrimaryClip()) return "";
            ClipData c = cm.getPrimaryClip();
            if (c == null || c.getItemCount() == 0) return "";
            CharSequence t = c.getItemAt(0).coerceToText(ctx);
            return t == null ? "" : t.toString();
        } catch (Throwable t) {
            return "";
        }
    }

    private void copyToClipboard(String text) {
        try {
            ClipboardManager cm = (ClipboardManager) ctx.getSystemService(Context.CLIPBOARD_SERVICE);
            if (cm != null) cm.setPrimaryClip(ClipData.newPlainText("Gemini", text));
        } catch (Throwable ignored) {
        }
    }

    private void openLinuxToolbox() {
        try {
            Intent i = ctx.getPackageManager().getLaunchIntentForPackage("os.gbos.linuxhost");
            if (i == null) {
                toast("Abre Linux Toolbox desde el escritorio");
                return;
            }
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            ctx.startActivity(i);
        } catch (Throwable t) {
            Log.w(TAG, "openLinuxToolbox: " + t);
            toast("Abre Linux Toolbox desde el escritorio");
        }
    }

    private void focusInput() {
        if (input == null) return;
        input.post(new Runnable() {
            public void run() {
                try {
                    input.requestFocus();
                    InputMethodManager imm = (InputMethodManager) ctx.getSystemService(Context.INPUT_METHOD_SERVICE);
                    if (imm != null) imm.showSoftInput(input, InputMethodManager.SHOW_IMPLICIT);
                } catch (Throwable ignored) {
                }
            }
        });
    }

    private void hideKeyboard() {
        try {
            InputMethodManager imm = (InputMethodManager) ctx.getSystemService(Context.INPUT_METHOD_SERVICE);
            if (imm != null && input != null) {
                imm.hideSoftInputFromWindow(input.getWindowToken(), 0);
            }
        } catch (Throwable ignored) {
        }
    }

    private void toast(String s) {
        try {
            Toast.makeText(ctx, s, Toast.LENGTH_SHORT).show();
        } catch (Throwable ignored) {
        }
    }

    private int dp(int v) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v,
                ctx.getResources().getDisplayMetrics()));
    }

    private static String read(File f) {
        FileInputStream in = null;
        try {
            in = new FileInputStream(f);
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return new String(out.toByteArray(), "UTF-8").trim();
        } catch (Throwable t) {
            return "";
        } finally {
            if (in != null) {
                try {
                    in.close();
                } catch (Throwable ignored) {
                }
            }
        }
    }
}
