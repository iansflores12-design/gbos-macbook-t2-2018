package org.gbos.touchbar;

import android.app.Activity;
import android.app.KeyguardManager;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.util.Log;
import android.view.WindowManager;

/**
 * Ventana transparente que aparece sobre el bloqueo y pide el PIN/huella
 * nativo de Android (el "bouncer" del keyguard). No dibuja nada: solo existe
 * para que requestDismissKeyguard() tenga una Activity en primer plano.
 *
 * Extra "target":
 *   unlock  solo desbloquea (por defecto)
 *   pin     tras desbloquear abre Ajustes > Seguridad (crear el PIN)
 *   enroll  tras desbloquear abre el alta de huella del sistema
 */
public class LockBarActivity extends Activity {

    static final String EXTRA_TARGET = "org.gbos.touchbar.extra.TARGET";
    private static final String TAG = "gbos-touchbar";

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true);
            setTurnScreenOn(true);
        } else {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED
                    | WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON);
        }
        final String target = state != null ? state.getString(EXTRA_TARGET)
                : getIntent().getStringExtra(EXTRA_TARGET);
        KeyguardManager km = (KeyguardManager) getSystemService(Context.KEYGUARD_SERVICE);
        if (km == null || !km.isKeyguardLocked()) {
            afterDismiss(target);
            return;
        }
        try {
            km.requestDismissKeyguard(this, new KeyguardManager.KeyguardDismissCallback() {
                @Override public void onDismissSucceeded() { afterDismiss(target); }
                @Override public void onDismissCancelled() { finish(); }
                @Override public void onDismissError() { finish(); }
            });
        } catch (Throwable t) {
            Log.w(TAG, "requestDismissKeyguard: " + t);
            finish();
        }
    }

    private void afterDismiss(String target) {
        try {
            if ("pin".equals(target)) {
                startActivity(new Intent(Settings.ACTION_SECURITY_SETTINGS));
            } else if ("enroll".equals(target)) {
                startActivity(new Intent("android.settings.FINGERPRINT_ENROLL"));
            }
        } catch (Throwable t) {
            Log.w(TAG, "no pude abrir " + target + ": " + t);
        }
        finish();
    }
}
