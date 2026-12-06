package com.github.catvod.crawler;

/** TVBox 日志工具桩：Guard 解包后的真实实现类会调用它 */
public class SpiderDebug {
    public static boolean debug = false;

    public static void log(String msg) {
        if (debug) System.err.println("[spider] " + msg);
    }

    public static void log(String tag, String msg) {
        if (debug) System.err.println("[spider] " + tag + " " + msg);
    }

    public static void log(Object o) {
        if (debug) System.err.println("[spider] " + o);
    }

    public static void log(Throwable e) {
        if (debug && e != null) e.printStackTrace();
    }

    public static void log(String tag, Throwable e) {
        if (debug && e != null) {
            System.err.println("[spider] " + tag);
            e.printStackTrace();
        }
    }

    public static void log(String tag, String msg, Throwable e) {
        log(tag, msg);
        log(e);
    }
}
