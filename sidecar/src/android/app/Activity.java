package android.app;

import android.content.Context;

public class Activity extends Context {
    public void runOnUiThread(Runnable r) { r.run(); }
    public boolean isFinishing() { return false; }
    public boolean isDestroyed() { return false; }
}