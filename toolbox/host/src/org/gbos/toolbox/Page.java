package org.gbos.toolbox;

import android.widget.LinearLayout;

import org.json.JSONObject;

abstract class Page {
    abstract String name();
    abstract void build(LinearLayout root, JSONObject st, Host h);
}
