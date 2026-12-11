package org.gbos.touchbar;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Shader;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.speech.tts.TextToSpeech;
import android.speech.tts.UtteranceProgressListener;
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
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.util.Locale;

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
 *
 * Abajo corre una luz estilo lightbar de Chromebook: azul/rojo/amarillo/verde
 * en movimiento mientras piensa, más rápida mientras escribe la respuesta y
 * mientras la lee en voz alta.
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
    private Button read;
    private Button config;
    private Button send;
    private GlowBar glow;

    private TextToSpeech tts;
    private boolean ttsReady;
    private boolean ttsSpeaking;
    private String pendingSpeech;

    private int stateSeq;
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
                    WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                            | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                            | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                    android.graphics.PixelFormat.TRANSLUCENT);
            lp.gravity = Gravity.TOP | Gravity.CENTER_HORIZONTAL;
            // La tarjeta llena la pantalla; el cuadro de texto está arriba para
            // que el teclado nunca lo tape y la respuesta tiene el resto.
            lp.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
                    | WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE;
            wm.addView(root, lp);
            focusInput();
            setState("ready");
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
        stopSpeech();
        setState("idle");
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
        read = null;
        config = null;
        send = null;
        glow = null;
    }

    private View build() {
        FrameLayout shell = new FrameLayout(ctx);
        shell.setBackgroundColor(0xC40A0A0C);
        shell.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                hide();
            }
        });

        LinearLayout card = new LinearLayout(ctx);
        card.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(BG);
        bg.setCornerRadius(dp(24));
        bg.setStroke(dp(1), 0x33FFFFFF);
        card.setBackground(bg);
        card.setPadding(dp(18), dp(16), dp(18), dp(30));
        card.setClickable(true);
        FrameLayout.LayoutParams cl = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
        cl.setMargins(dp(12), dp(16), dp(12), dp(14));
        shell.addView(card, cl);

        // cabecera
        LinearLayout head = row();
        TextView title = new TextView(ctx);
        title.setText("Gemini");
        title.setTextColor(TEXT);
        title.setTextSize(20);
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
        close.setTextSize(26);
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
        input.setTextSize(15);
        input.setMinLines(2);
        input.setMaxLines(5);
        input.setGravity(Gravity.TOP | Gravity.START);
        input.setInputType(InputType.TYPE_CLASS_TEXT
                | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        input.setImeOptions(EditorInfo.IME_ACTION_NONE);
        GradientDrawable ib = new GradientDrawable();
        ib.setColor(CARD);
        ib.setCornerRadius(dp(14));
        ib.setStroke(dp(1), 0x33FFFFFF);
        input.setBackground(ib);
        input.setPadding(dp(12), dp(10), dp(12), dp(10));
        LinearLayout.LayoutParams il = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        il.topMargin = dp(12);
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

        // conversación
        answerScroll = new ScrollView(ctx);
        answer = new TextView(ctx);
        answer.setTextColor(MUTED);
        answer.setTextSize(14);
        answer.setTextIsSelectable(true);
        answer.setText("La respuesta aparece aquí.\n\nLa luz de abajo se mueve mientras Gemini piensa, escribe y habla.");
        GradientDrawable ab = new GradientDrawable();
        ab.setColor(CARD);
        ab.setCornerRadius(dp(14));
        answer.setBackground(ab);
        answer.setPadding(dp(14), dp(12), dp(14), dp(12));
        answerScroll.addView(answer);
        LinearLayout.LayoutParams al = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        al.topMargin = dp(10);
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
        read = smallButton("Leer");
        read.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) {
                if (answer == null) return;
                speak(answer.getText().toString());
            }
        });
        read.setVisibility(View.GONE);
        foot.addView(read);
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

        glow = new GlowBar(ctx);
        FrameLayout.LayoutParams gl = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(48));
        gl.gravity = Gravity.BOTTOM;
        shell.addView(glow, gl);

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
        stopSpeech();
        if (answerScroll != null) answerScroll.setVisibility(View.VISIBLE);
        if (copy != null) copy.setVisibility(View.GONE);
        if (read != null) read.setVisibility(View.GONE);
        if (config != null) config.setVisibility(View.GONE);
        if (send != null) send.setEnabled(false);
        if (answer != null) {
            answer.setText("");
            answer.setTextColor(TEXT);
        }
        setStatus("Pensando… se envía a Google con tu clave");
        setState("thinking");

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
        return new File("/data/local/tmp/gbos-gemini/" + id + ".json");
    }

    private void done() {
        currentId = null;
        if (send != null) send.setEnabled(true);
    }

    private void showAnswer(final String text) {
        if (answer == null || answerScroll == null) return;
        answer.setTextColor(TEXT);
        answer.setText("");
        answerScroll.setVisibility(View.VISIBLE);
        if (copy != null) copy.setVisibility(View.VISIBLE);
        if (read != null) read.setVisibility(View.VISIBLE);
        setStatus("Respuesta lista · Copiar o Leer");
        setState("talking");

        final int step = Math.max(1, text.length() / 180);
        final int[] at = {0};
        final Runnable[] tick = new Runnable[1];
        tick[0] = new Runnable() {
            public void run() {
                if (cancelled || answer == null) return;
                at[0] = Math.min(text.length(), at[0] + step);
                answer.setText(text.substring(0, at[0]));
                answerScroll.post(new Runnable() {
                    public void run() {
                        answerScroll.fullScroll(View.FOCUS_DOWN);
                    }
                });
                if (at[0] < text.length()) {
                    ui.postDelayed(tick[0], 14);
                } else {
                    // la luz sigue un momento, como si terminara de hablar
                    setState("talking");
                }
            }
        };
        ui.post(tick[0]);
    }

    private void showError(String error, String where) {
        if (answer == null || answerScroll == null) return;
        String lower = error.toLowerCase();
        answer.setTextColor(0xFFFFB4A9);
        answer.setText(error);
        answerScroll.setVisibility(View.VISIBLE);
        answerScroll.post(new Runnable() {
            public void run() {
                answerScroll.fullScroll(View.FOCUS_UP);
            }
        });
        if (read != null) read.setVisibility(View.GONE);
        if (copy != null) copy.setVisibility(View.VISIBLE);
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
        setState("error");
    }

    private void setStatus(String s) {
        if (status != null) status.setText(s);
    }

    /** Estado de la luz: idle, ready, thinking, talking, speaking, error. */
    private void setState(final String mode) {
        final String m = mode == null ? "idle" : mode;
        stateSeq++;
        final int seq = stateSeq;
        if (ctx instanceof TouchBarService) {
            ((TouchBarService) ctx).setGeminiState(m);
        }
        if (glow != null) glow.setMode(m);
        long idleAfter = 0;
        if ("talking".equals(m)) idleAfter = 1400;
        else if ("error".equals(m)) idleAfter = 3000;
        if (idleAfter > 0) {
            ui.postDelayed(new Runnable() {
                public void run() {
                    if (seq == stateSeq && !ttsSpeaking) {
                        stateSeq++;
                        if (ctx instanceof TouchBarService) {
                            ((TouchBarService) ctx).setGeminiState("idle");
                        }
                        if (glow != null) glow.setMode("idle");
                    }
                }
            }, idleAfter);
        }
    }

    /* ---------------- voz ---------------- */

    private void speak(String text) {
        if (TextUtils.isEmpty(text)) return;
        if (tts == null) {
            pendingSpeech = text;
            initTts();
            return;
        }
        if (!ttsReady) {
            toast("La voz del sistema no está disponible");
            return;
        }
        tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "gbos-gemini");
        setState("speaking");
    }

    private void initTts() {
        try {
            tts = new TextToSpeech(ctx, new TextToSpeech.OnInitListener() {
                public void onInit(int status) {
                    TextToSpeech self = tts;
                    if (self == null) return;
                    if (status != TextToSpeech.SUCCESS) {
                        Log.w(TAG, "TTS no disponible: " + status);
                        pendingSpeech = null;
                        return;
                    }
                    int r = self.setLanguage(new Locale("es", "ES"));
                    ttsReady = r != TextToSpeech.LANG_MISSING_DATA
                            && r != TextToSpeech.LANG_NOT_SUPPORTED;
                    self.setOnUtteranceProgressListener(new UtteranceProgressListener() {
                        public void onStart(String id) {
                            ttsSpeaking = true;
                            ui.post(new Runnable() {
                                public void run() {
                                    setState("speaking");
                                }
                            });
                        }

                        public void onDone(String id) {
                            ttsSpeaking = false;
                            ui.post(new Runnable() {
                                public void run() {
                                    setState("idle");
                                }
                            });
                        }

                        public void onError(String id) {
                            ttsSpeaking = false;
                            ui.post(new Runnable() {
                                public void run() {
                                    setState("idle");
                                }
                            });
                        }
                    });
                    if (pendingSpeech != null) {
                        String p = pendingSpeech;
                        pendingSpeech = null;
                        speak(p);
                    } else if (!ttsReady) {
                        Log.w(TAG, "TTS sin voz en español");
                    }
                }
            });
        } catch (Throwable t) {
            Log.w(TAG, "initTts: " + t);
            toast("La voz del sistema no está disponible");
        }
    }

    private void stopSpeech() {
        ttsSpeaking = false;
        pendingSpeech = null;
        if (tts != null) {
            try {
                tts.stop();
            } catch (Throwable ignored) {
            }
        }
    }

    /* ---------------- utilidades ---------------- */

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

    /**
     * Luz inferior tipo lightbar: una línea con los colores de Google y un halo
     * que respira. Más rápida al pensar, al escribir y al hablar.
     */
    static final class GlowBar extends View {

        private static final int[] COLORS = {
                0xFF4285F4, 0xFFEA4335, 0xFFFBBC05, 0xFF34A853, 0xFF4285F4
        };

        private final Paint core = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint halo = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Matrix shift = new Matrix();
        private final android.animation.ValueAnimator anim;
        private Shader shader;
        private float phase;
        private float pulse = .6f;
        private String mode = "idle";

        GlowBar(Context c) {
            super(c);
            setLayerType(LAYER_TYPE_SOFTWARE, null);
            core.setStrokeWidth(dp(2.4f));
            halo.setAlpha(105);
            halo.setMaskFilter(new android.graphics.BlurMaskFilter(dp(12f),
                    android.graphics.BlurMaskFilter.Blur.NORMAL));
            anim = android.animation.ValueAnimator.ofFloat(0f, 1f);
            anim.setRepeatCount(android.animation.ValueAnimator.INFINITE);
            anim.setInterpolator(new android.view.animation.LinearInterpolator());
            anim.addUpdateListener(new android.animation.ValueAnimator.AnimatorUpdateListener() {
                public void onAnimationUpdate(android.animation.ValueAnimator a) {
                    phase = (Float) a.getAnimatedValue();
                    pulse = (float) (0.55 + 0.45 * (0.5 + 0.5 * Math.sin(phase * Math.PI * 2)));
                    invalidate();
                }
            });
            anim.setDuration(3000);
            anim.start();
        }

        void setMode(String m) {
            mode = m == null ? "idle" : m;
            long d;
            if ("speaking".equals(mode)) d = 800;
            else if ("talking".equals(mode)) d = 1400;
            else if ("thinking".equals(mode)) d = 2000;
            else if ("error".equals(mode)) d = 1100;
            else if ("ready".equals(mode)) d = 3600;
            else d = 5200;
            anim.cancel();
            anim.setDuration(d);
            anim.start();
            invalidate();
        }

        private float level() {
            if ("thinking".equals(mode)) return .62f;
            if ("talking".equals(mode)) return .74f;
            if ("speaking".equals(mode)) return .88f;
            if ("error".equals(mode)) return .7f;
            if ("ready".equals(mode)) return .4f;
            return .22f;
        }

        @Override
        protected void onSizeChanged(int w, int h, int ow, int oh) {
            super.onSizeChanged(w, h, ow, oh);
            if (w <= 0) return;
            shader = new LinearGradient(0, 0, w, 0, COLORS, null, Shader.TileMode.REPEAT);
            core.setShader(shader);
            halo.setShader(shader);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            if (shader == null) return;
            float w = getWidth();
            float h = getHeight();
            shift.setTranslate(phase * w, 0);
            shader.setLocalMatrix(shift);
            int a = (int) (255 * level() * (0.62f + 0.38f * pulse));
            float y = h - dp(3f);
            core.setAlpha(Math.min(255, a));
            halo.setAlpha(Math.min(255, (int) (a * 0.55f)));
            canvas.drawRect(0, y - dp(1.4f), w, y + dp(1.4f), core);
            canvas.drawRect(0, y - dp(22), w, y, halo);
        }

        @Override
        protected void onDetachedFromWindow() {
            anim.cancel();
            super.onDetachedFromWindow();
        }

        private float dp(float v) {
            return TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v,
                    getResources().getDisplayMetrics());
        }
    }
}
