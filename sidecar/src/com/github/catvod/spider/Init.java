package com.github.catvod.spider;

import android.content.Context;

/** 兜底 Init：仅当 jar 内没有自带 Init 时才会用到（child-first 加载保证 jar 优先） */
public class Init {
    public static Context context;
    public static void init(Context c) { context = c; }
    public static void init(Context c, String extend) { context = c; }
    public static String getProxyUrl() { return ""; }
    public static int getProxyPort() { return 0; }
}