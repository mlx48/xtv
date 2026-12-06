package android.util;

public class Log {
    public static int v(String tag, String msg) { return 0; }
    public static int v(String tag, String msg, Throwable t) { return 0; }
    public static int d(String tag, String msg) { return 0; }
    public static int d(String tag, String msg, Throwable t) { return 0; }
    public static int i(String tag, String msg) { return 0; }
    public static int i(String tag, String msg, Throwable t) { return 0; }
    public static int w(String tag, String msg) { return 0; }
    public static int w(String tag, String msg, Throwable t) { return 0; }
    public static int w(String tag, Throwable t) { return 0; }
    public static int e(String tag, String msg) { System.err.println("[" + tag + "] " + msg); return 0; }
    public static int e(String tag, String msg, Throwable t) { System.err.println("[" + tag + "] " + msg); return 0; }
    public static boolean isLoggable(String tag, int level) { return false; }
    public static String getStackTraceString(Throwable t) { return t == null ? "" : t.toString(); }
    public static int println(int priority, String tag, String msg) { return 0; }
}