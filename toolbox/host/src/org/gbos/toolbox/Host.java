package org.gbos.toolbox;

/** What a page needs from the activity. */
interface Host {
    Ui ui();
    /** Queue one daemon command silently (sliders, switches) and refresh the state shortly after. */
    void quiet(String op, String... kv);
    /** Queue one daemon command and show a short confirmation. */
    void send(String message, String op, String... kv);
}
