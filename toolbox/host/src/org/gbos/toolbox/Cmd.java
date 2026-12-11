package org.gbos.toolbox;

import java.io.UnsupportedEncodingException;
import java.net.URLEncoder;

/** Builds "op|key=value" lines for gbos-toolboxd. No android.* so it can run on a plain JVM. */
final class Cmd {
    private Cmd() {}

    static String line(String op, String... kv) {
        StringBuilder b = new StringBuilder(op);
        for (int i = 0; i + 1 < kv.length; i += 2) {
            if (kv[i + 1] == null) continue;
            b.append('|').append(kv[i]).append('=').append(enc(kv[i + 1]));
        }
        return b.toString();
    }

    /** Same output as JavaScript's encodeURIComponent, which the daemon decodes. */
    static String enc(String v) {
        try {
            return URLEncoder.encode(v, "UTF-8").replace("+", "%20").replace("*", "%2A")
                    .replace("%7E", "~").replace("%21", "!").replace("%27", "'")
                    .replace("%28", "(").replace("%29", ")");
        } catch (UnsupportedEncodingException e) {
            return "";
        }
    }
}
