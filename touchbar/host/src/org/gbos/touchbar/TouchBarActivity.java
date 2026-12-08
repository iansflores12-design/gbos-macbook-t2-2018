package org.gbos.touchbar;

import android.app.Activity;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.util.Log;

/**
 * Arranque en primer plano de la barra.
 *
 * Android rechaza "am start-service" desde un uid en segundo plano
 * ("app is in background uid null"). Una Activity exportada sí puede arrancar
 * el servicio, y el servicio llama a startForeground() para quedarse vivo.
 *
 * Se lanza desde touchbar-user10.sh:
 *   am start --user 10 -n org.gbos.touchbar/.TouchBarActivity \
 *      -d "file:///postinstall/gbos/touchbar/index.html?app=desktop&..."
 */
public class TouchBarActivity extends Activity {

    private static final String TAG = "gbos-touchbar";

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Intent src = getIntent();
        Intent svc = new Intent(this, TouchBarService.class);
        if (src != null && src.getData() != null) {
            svc.setData(src.getData());
        }
        try {
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(svc);
            else startService(svc);
        } catch (Throwable t) {
            Log.w(TAG, "no pude arrancar el servicio: " + t);
        }
        finish();
    }
}
