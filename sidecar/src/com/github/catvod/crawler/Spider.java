package com.github.catvod.crawler;

import android.content.Context;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** TVBox 宿主提供的爬虫基类（旧接口），jar 里的 csp_ 类继承它 */
public class Spider {
    public void init(Context context) {}
    public void init(Context context, String extend) { init(context); }
    public String homeContent(boolean filter) { return ""; }
    public String homeVideoContent() { return ""; }
    public String categoryContent(String tid, String pg, boolean filter, HashMap<String, String> extend) { return ""; }
    public String detailContent(List<String> ids) { return ""; }
    public String searchContent(String key, boolean quick) { return ""; }
    public String searchContent(String key, boolean quick, String pg) { return searchContent(key, quick); }
    public String playerContent(String flag, String id, List<String> vipFlags) { return ""; }
    public boolean manualVideoCheck() { return false; }
    public boolean isVideoFormat(String url) { return false; }
    public void destroy() {}
    public String action(String action) { return ""; }
    public Object[] proxyLocal(Map<String, String> params) { return null; }
    public String proxyRule(List<String> rules) { return ""; }
}