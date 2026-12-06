package android.net;

import java.net.URI;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;

public class Uri {
    private final String raw;
    private URI uri;

    private Uri(String s) { this.raw = s; try { this.uri = URI.create(s); } catch (Exception ignore) {} }

    public static Uri parse(String s) { return new Uri(s); }
    public static Uri EMPTY = new Uri("");

    public String getScheme() { return uri == null ? null : uri.getScheme(); }
    public String getHost() { return uri == null ? null : uri.getHost(); }
    public int getPort() { return uri == null ? -1 : uri.getPort(); }
    public String getPath() { return uri == null ? null : uri.getPath(); }
    public String getQuery() { return uri == null ? null : uri.getQuery(); }
    public String getAuthority() { return uri == null ? null : uri.getAuthority(); }
    public String getLastPathSegment() {
        String p = getPath();
        if (p == null) return null;
        int i = p.lastIndexOf('/');
        return i >= 0 ? p.substring(i + 1) : p;
    }

    public String getQueryParameter(String key) {
        String q = getQuery();
        if (q == null) return null;
        for (String pair : q.split("&")) {
            int i = pair.indexOf('=');
            String k = i > 0 ? pair.substring(0, i) : pair;
            if (k.equals(key)) {
                try { return i > 0 ? URLDecoder.decode(pair.substring(i + 1), StandardCharsets.UTF_8) : ""; }
                catch (Exception e) { return pair.substring(i + 1); }
            }
        }
        return null;
    }

    public Map<String, String> getQueryParameters() {
        Map<String, String> m = new LinkedHashMap<>();
        String q = getQuery();
        if (q != null) for (String pair : q.split("&")) {
            int i = pair.indexOf('=');
            if (i > 0) m.put(pair.substring(0, i), pair.substring(i + 1));
        }
        return m;
    }

    public String toString() { return raw; }
}