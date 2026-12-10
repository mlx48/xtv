package xtvd;

import com.sun.net.httpserver.Headers;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.*;
import java.net.HttpURLConnection;
import java.net.InetSocketAddress;
import java.net.URL;
import java.net.URLDecoder;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.GZIPInputStream;

/**
 * 本地播放代理，对应 TVBox 安卓端的 127.0.0.1:9978，并借鉴 LibreTV 的流处理：
 *  - 所有播放地址统一经此代理转发（补 Referer / UA、透传 Range）
 *  - m3u8 分片 / 密钥 / 音轨 / 初始化段全部重写回代理
 *  - 三级广告分片过滤（URL 特征 adjump、长段夹短段、片头插入段），逻辑同 LibreTV m3u8.ts
 *  - 剥离采集站把视频分片伪装成 PNG/JPEG/GIF 图片的外壳（TVBox 安卓端同款处理）
 */
public final class ProxyServer {

    public static final int PORT = 9978;
    private static final String DEFAULT_UA =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";
    private static HttpServer server;

    private ProxyServer() {}

    public static synchronized void start() {
        if (server != null) return;
        try {
            server = HttpServer.create(new InetSocketAddress("127.0.0.1", PORT), 128);
            server.createContext("/proxy", ProxyServer::handle);
            server.createContext("/", ProxyServer::handle);
            server.setExecutor(Executors.newFixedThreadPool(16, r -> {
                Thread t = new Thread(r, "xtv-proxy");
                t.setDaemon(true);
                return t;
            }));
            server.start();
            System.out.println("[xtvd] 本地代理已启动 http://127.0.0.1:" + PORT);
        } catch (Throwable e) {
            System.err.println("[xtvd] 本地代理启动失败（端口 " + PORT + " 可能被占用）: " + e);
            server = null;
        }
    }

    private static void handle(HttpExchange ex) {
        try {
            Map<String, String> q = parseQuery(ex.getRequestURI().getRawQuery());
            String target = q.get("url");
            String doName = q.get("do");

            if ("wexautodanmu".equals(doName)) {
                sendText(ex, 200, "#EXTM3U\n#EXT-X-ENDLIST\n");
                return;
            }
            if (target == null || target.isEmpty()) {
                sendError(ex, 400, "missing url");
                return;
            }

            URL u = new URL(target);
            HttpURLConnection c = (HttpURLConnection) u.openConnection();
            c.setInstanceFollowRedirects(true);
            c.setConnectTimeout(15000);
            c.setReadTimeout(30000);
            c.setRequestProperty("User-Agent", orDefault(q.get("ua"), DEFAULT_UA));
            c.setRequestProperty("Referer",
                    orDefault(q.get("referer"), u.getProtocol() + "://" + u.getHost() + "/"));
            c.setRequestProperty("Accept", "*/*");
            String rangeHeader = ex.getRequestHeaders().getFirst("Range");
            if (rangeHeader != null) c.setRequestProperty("Range", rangeHeader);

            int code = c.getResponseCode();
            String ct = c.getContentType();
            String enc = c.getContentEncoding();

            // 上游 4xx/5xx / 无实体状态：原样透传状态码与内容类型。
            // 之前的实现直接 getInputStream() 会抛 FileNotFoundException，被最外层 catch 兜成
            // “502 + application/vnd.apple.mpegurl”，播放器拿到的是假流而不是错误。
            if (code >= 400 || code == 204 || code == 304) {
                byte[] errBody = readErrorBody(c, 64 * 1024);
                Headers h = ex.getResponseHeaders();
                h.set("Access-Control-Allow-Origin", "*");
                h.set("Content-Type", ct != null ? ct : "text/plain; charset=utf-8");
                ex.sendResponseHeaders(code, errBody.length == 0 ? -1 : errBody.length);
                if (errBody.length > 0) {
                    try (OutputStream os = ex.getResponseBody()) { os.write(errBody); }
                }
                ex.close();
                return;
            }

            InputStream raw = c.getInputStream();
            if (enc != null && enc.toLowerCase().contains("gzip")) raw = new GZIPInputStream(raw);
            BufferedInputStream in = new BufferedInputStream(raw, 64 * 1024);

            // m3u8 判定：Content-Type / 扩展名 / 内容嗅探（有些源 CT 给错）
            in.mark(16);
            byte[] head = new byte[16];
            int hn = in.read(head);
            in.reset();
            String headStr = hn > 0 ? new String(head, 0, hn, StandardCharsets.UTF_8) : "";
            boolean isM3U8 = (ct != null && ct.toLowerCase().contains("mpegurl"))
                    || target.toLowerCase().contains(".m3u8")
                    || headStr.trim().startsWith("#EXTM3U");

            if (isM3U8 && code >= 200 && code < 300) {
                String text = readAll(in);
                String filtered = stripAdGroups(text);
                String rewritten = rewritePlaylist(filtered, u, doName, q);
                sendText(ex, 200, rewritten);
                return;
            }

            // 二进制分片：先嗅探是否被伪装成图片，是则剥壳后整体下发（忽略 Range）
            byte[] magic = new byte[12];
            int mn = 0;
            in.mark(12);
            mn = in.read(magic);
            in.reset();
            if (mn >= 8 && isImageShell(magic, mn)) {
                byte[] all = readAllBytes(in);
                byte[] stripped = stripImageShell(all);
                Headers h = ex.getResponseHeaders();
                h.set("Access-Control-Allow-Origin", "*");
                h.set("Content-Type", "video/mp2t");
                h.set("Accept-Ranges", "none");
                ex.sendResponseHeaders(200, stripped.length);
                try (OutputStream os = ex.getResponseBody()) { os.write(stripped); }
                ex.close();
                return;
            }

            Headers h = ex.getResponseHeaders();
            h.set("Access-Control-Allow-Origin", "*");
            if (ct != null) h.set("Content-Type", ct);
            String cr = c.getHeaderField("Content-Range");
            if (cr != null) h.set("Content-Range", cr);
            String cl = c.getHeaderField("Content-Length");
            long len = -1;
            try { if (cl != null) len = Long.parseLong(cl.trim()); } catch (Exception ignore) {}

            ex.sendResponseHeaders(code, len >= 0 ? len : 0);
            if (code >= 200 && code < 300) {
                copy(in, ex.getResponseBody());
            }
            ex.close();
        } catch (Throwable e) {
            try { sendError(ex, 502, "proxy error: " + e); } catch (Throwable ignore) {}
        }
    }

    /** 读取上游错误体（优先 getErrorStream），带上限避免把大页面全吃进内存 */
    private static byte[] readErrorBody(HttpURLConnection c, int limit) {
        InputStream in = null;
        try { in = c.getErrorStream(); } catch (Throwable ignore) {}
        if (in == null) { try { in = c.getInputStream(); } catch (Throwable ignore) {} }
        if (in == null) return new byte[0];
        try (InputStream s = in) {
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while (bo.size() < limit && (n = s.read(buf)) > 0) bo.write(buf, 0, n);
            return bo.toByteArray();
        } catch (Throwable t) {
            return new byte[0];
        }
    }

    // ===================== 图片外壳剥离 =====================

    private static boolean isImageShell(byte[] b, int n) {
        if (n >= 8 && (b[0] & 0xFF) == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G') return true; // PNG
        if (n >= 3 && (b[0] & 0xFF) == 0xFF && (b[1] & 0xFF) == 0xD8 && (b[2] & 0xFF) == 0xFF) return true; // JPEG
        if (n >= 6 && b[0] == 'G' && b[1] == 'I' && b[2] == 'F' && b[3] == '8') return true; // GIF
        return false;
    }

    /** 去掉图片外壳，返回其后的真实视频负载；识别失败则原样返回。
     *  采集站的伪装壳往往是「PNG/JPEG 头 + 不完整图像块 + 直接拼接的视频」，
     *  没有合法 IEND，所以靠扫描第一个视频同步码（TS/H264/MP4）定位负载起点最稳。 */
    private static byte[] stripImageShell(byte[] d) {
        int off = findVideoStart(d, 8, Math.min(d.length, 8192));
        if (off <= 0 || off >= d.length) return d;
        byte[] out = new byte[d.length - off];
        System.arraycopy(d, off, out, 0, out.length);
        return out;
    }

    /** 在 [from, limit) 内找第一个视频负载起点：TS 同步字节 / H264-H265 起始码 / MP4 ftyp */
    private static int findVideoStart(byte[] d, int from, int limit) {
        for (int i = from; i < limit; i++) {
            // TS：0x47 每 188 字节，连续 5 个同步包才算（避免压缩数据里的巧合）
            if ((d[i] & 0xFF) == 0x47 && i + 752 < d.length
                    && (d[i + 188] & 0xFF) == 0x47 && (d[i + 376] & 0xFF) == 0x47
                    && (d[i + 564] & 0xFF) == 0x47 && (d[i + 752] & 0xFF) == 0x47) return i;
            // MP4：....ftyp
            if (i + 8 < d.length && d[i + 4] == 'f' && d[i + 5] == 't' && d[i + 6] == 'y' && d[i + 7] == 'p') return i;
            // H264/H265：00 00 00 01 + NAL 头（SPS/PPS/IDR/非IDR/SEI/AUD）
            if (i + 5 < d.length && d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 0 && d[i + 3] == 1) {
                int nal = d[i + 4] & 0xFF;
                if (nal == 0x67 || nal == 0x68 || nal == 0x65 || nal == 0x41 || nal == 0x09 || nal == 0x06 || nal == 0x40 || nal == 0x42) return i;
            }
            if (i + 4 < d.length && d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 1) {
                int nal = d[i + 3] & 0xFF;
                if (nal == 0x67 || nal == 0x68 || nal == 0x65 || nal == 0x41 || nal == 0x09 || nal == 0x06) return i;
            }
        }
        return -1;
    }

    // ===================== m3u8 重写 =====================

    private static String rewritePlaylist(String text, URL base, String doName, Map<String, String> q) {
        StringBuilder sb = new StringBuilder(text.length() + 256);
        for (String line : text.split("\n", -1)) {
            String t = line.trim();
            if (t.isEmpty()) { sb.append(line).append('\n'); continue; }
            if (t.startsWith("#")) {
                String out = line;
                out = replaceAttrURI(out, base, doName, q);
                sb.append(out).append('\n');
                continue;
            }
            try {
                URL abs = new URL(base, t);
                sb.append(wrap(abs.toString(), doName, q)).append('\n');
            } catch (Exception e) {
                sb.append(line).append('\n');
            }
        }
        return sb.toString();
    }

    /** 重写所有 URI="..." 属性（KEY / MAP / MEDIA / I-FRAME / SESSION-KEY） */
    private static String replaceAttrURI(String line, URL base, String doName, Map<String, String> q) {
        if (!line.contains("URI=\"")) return line;
        Matcher m = Pattern.compile("URI=\"([^\"]+)\"").matcher(line);
        StringBuffer sb = new StringBuffer();
        while (m.find()) {
            String uri = m.group(1);
            String repl;
            try {
                URL abs = new URL(base, uri);
                repl = "URI=\"" + wrap(abs.toString(), doName, q) + "\"";
            } catch (Exception e) {
                repl = m.group(0);
            }
            m.appendReplacement(sb, Matcher.quoteReplacement(repl));
        }
        m.appendTail(sb);
        return sb.toString();
    }

    private static String wrap(String abs, String doName, Map<String, String> q) {
        if (abs.startsWith("http://127.0.0.1:" + PORT)) return abs; // 已是本代理，不二次包
        try {
            StringBuilder sb = new StringBuilder("http://127.0.0.1:" + PORT + "/proxy?url=")
                    .append(URLEncoder.encode(abs, "UTF-8"));
            if (doName != null && !doName.isEmpty() && !"proxy".equals(doName)) {
                sb.append("&do=").append(URLEncoder.encode(doName, "UTF-8"));
            }
            if (q.get("referer") != null) sb.append("&referer=").append(URLEncoder.encode(q.get("referer"), "UTF-8"));
            if (q.get("ua") != null) sb.append("&ua=").append(URLEncoder.encode(q.get("ua"), "UTF-8"));
            return sb.toString();
        } catch (Exception e) {
            return abs;
        }
    }

    // ===================== 广告过滤（同 LibreTV m3u8.ts） =====================

    private static boolean isDisc(String l) { return l.trim().equals("#EXT-X-DISCONTINUITY"); }
    private static boolean isSegment(String l) {
        String t = l.trim();
        return !t.isEmpty() && !t.startsWith("#");
    }
    private static double extinf(String l) {
        Matcher m = Pattern.compile("^#EXTINF:([\\d.]+)").matcher(l.trim());
        if (m.find()) { try { return Double.parseDouble(m.group(1)); } catch (Exception ignore) {} }
        return 0;
    }

    static String stripAdGroups(String content) {
        if (content == null || content.isEmpty()) return "";
        String r = stripMarkedAdGroups(content);
        r = stripInterstitialAdGroups(r);
        r = stripLeadAdGroup(r);
        r = stripLeadingDisc(r);
        return r;
    }

    private static final Pattern AD_URL = Pattern.compile("adjump|advert|/ads?/", Pattern.CASE_INSENSITIVE);

    /** URL 特征中插段：段内全部分片都命中 adjump/advert/ads 才整段剔除 */
    private static String stripMarkedAdGroups(String content) {
        String[] lines = content.split("\n", -1);
        boolean[] drop = new boolean[lines.length];
        int i = 0;
        while (i < lines.length) {
            if (!isDisc(lines[i])) { i++; continue; }
            int j = i + 1, count = 0;
            boolean allAd = true;
            while (j < lines.length && !isDisc(lines[j])) {
                if (isSegment(lines[j])) {
                    count++;
                    if (!AD_URL.matcher(lines[j].trim()).find()) allAd = false;
                }
                j++;
            }
            if (count > 0 && allAd) {
                drop[i] = true;
                for (int k = i + 1; k < j; k++) {
                    String t = lines[k].trim();
                    if (t.startsWith("#EXT-X-KEY") || t.startsWith("#EXT-X-MAP")) continue;
                    drop[k] = true;
                }
            }
            i = j;
        }
        return joinKept(lines, drop);
    }

    /** 长正片段（≥120s）之间的超短段（≤30s）视为中插广告 */
    private static String stripInterstitialAdGroups(String content) {
        String[] lines = content.split("\n", -1);
        List<int[]> disc = new ArrayList<>();
        for (int i = 0; i < lines.length; i++) if (isDisc(lines[i])) disc.add(new int[]{i});
        // 分组边界 [0, disc..., len]
        List<Integer> bounds = new ArrayList<>();
        bounds.add(0);
        for (int[] d : disc) bounds.add(d[0]);
        bounds.add(lines.length);
        int groups = bounds.size() - 1;
        double[] secs = new double[groups];
        int[] cnt = new int[groups];
        int[] start = new int[groups];
        int[] end = new int[groups];
        for (int k = 0; k < groups; k++) {
            start[k] = k == 0 ? 0 : bounds.get(k) + 1;
            end[k] = bounds.get(k + 1);
            for (int i = start[k]; i < end[k]; i++) {
                double s = extinf(lines[i]);
                if (s > 0) secs[k] += s;
                else if (isSegment(lines[i])) cnt[k]++;
            }
        }
        boolean[] drop = new boolean[lines.length];
        for (int k = 1; k < groups; k++) {
            if (cnt[k] == 0) continue;
            if (secs[k] <= 0 || secs[k] > 30) continue;
            if (secs[k - 1] < 120) continue;
            if (k + 1 >= groups || secs[k + 1] < 120) continue;
            drop[bounds.get(k)] = true;
            for (int i = start[k]; i < end[k]; i++) {
                String t = lines[i].trim();
                if (t.startsWith("#EXT-X-KEY") || t.startsWith("#EXT-X-MAP")) continue;
                drop[i] = true;
            }
        }
        return joinKept(lines, drop);
    }

    /** 片头插入段：首个分片前有 DISCONTINUITY、段≤90s 且≤20 片、其后仍有分段；多分组同构时跳过 */
    private static String stripLeadAdGroup(String content) {
        String[] lines = content.split("\n", -1);
        List<Integer> disc = new ArrayList<>();
        for (int i = 0; i < lines.length; i++) if (isDisc(lines[i])) disc.add(i);
        if (disc.isEmpty()) return content;
        // 多分组同构保护
        if (disc.size() >= 4) {
            int leadSize = groupSize(lines, disc.get(0) + 1, disc.get(1));
            List<Integer> others = new ArrayList<>();
            for (int g = 1; g < disc.size(); g++) {
                int to = g + 1 < disc.size() ? disc.get(g + 1) : lines.length;
                others.add(groupSize(lines, disc.get(g) + 1, to));
            }
            others.sort(Integer::compare);
            int median = others.get(others.size() / 2);
            if (Math.abs(leadSize - median) <= Math.max(3, median * 0.5)) return content;
        }
        int firstDisc = disc.get(0);
        for (int i = 0; i < firstDisc; i++) if (isSegment(lines[i])) return content;
        int nextDisc = -1;
        for (int idx : disc) if (idx > firstDisc) { nextDisc = idx; break; }
        if (nextDisc < 0) return content;
        double seconds = 0; int count = 0;
        for (int i = firstDisc + 1; i < nextDisc; i++) {
            double s = extinf(lines[i]);
            if (s > 0) seconds += s;
            else if (isSegment(lines[i])) count++;
        }
        if (count == 0 || count > 20) return content;
        if (seconds <= 0 || seconds > 90) return content;
        boolean[] drop = new boolean[lines.length];
        for (int i = firstDisc; i < nextDisc; i++) {
            String t = lines[i].trim();
            if (t.startsWith("#EXT-X-KEY") || t.startsWith("#EXT-X-MAP")) continue;
            drop[i] = true;
        }
        return joinKept(lines, drop);
    }

    private static int groupSize(String[] lines, int from, int to) {
        int seg = 0;
        for (int k = from; k < to; k++) if (isSegment(lines[k])) seg++;
        return seg;
    }

    private static String stripLeadingDisc(String content) {
        String[] lines = content.split("\n", -1);
        int firstSeg = -1;
        for (int i = 0; i < lines.length; i++) if (isSegment(lines[i])) { firstSeg = i; break; }
        if (firstSeg <= 0) return content;
        boolean[] drop = new boolean[lines.length];
        for (int i = 0; i < firstSeg; i++) if (isDisc(lines[i])) drop[i] = true;
        return joinKept(lines, drop);
    }

    private static String joinKept(String[] lines, boolean[] drop) {
        boolean any = false;
        for (boolean b : drop) if (b) { any = true; break; }
        if (!any) return String.join("\n", lines);
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < lines.length; i++) {
            if (drop[i]) continue;
            if (sb.length() > 0) sb.append('\n');
            sb.append(lines[i]);
        }
        return sb.toString();
    }

    // ===================== 工具 =====================

    private static void sendText(HttpExchange ex, int code, String body) throws IOException {
        byte[] b = body.getBytes(StandardCharsets.UTF_8);
        ex.getResponseHeaders().set("Content-Type", "application/vnd.apple.mpegurl");
        ex.getResponseHeaders().set("Access-Control-Allow-Origin", "*");
        ex.sendResponseHeaders(code, b.length);
        try (OutputStream os = ex.getResponseBody()) { os.write(b); }
        ex.close();
    }

    /** 错误响应：用 text/plain，绝不能带 m3u8 内容类型（否则播放器当成可播流） */
    private static void sendError(HttpExchange ex, int code, String body) throws IOException {
        byte[] b = body.getBytes(StandardCharsets.UTF_8);
        ex.getResponseHeaders().set("Content-Type", "text/plain; charset=utf-8");
        ex.getResponseHeaders().set("Access-Control-Allow-Origin", "*");
        ex.sendResponseHeaders(code, b.length);
        try (OutputStream os = ex.getResponseBody()) { os.write(b); }
        ex.close();
    }

    private static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buf = new byte[64 * 1024];
        int n;
        try { while ((n = in.read(buf)) > 0) out.write(buf, 0, n); } finally { in.close(); }
    }

    private static String readAll(InputStream in) throws IOException {
        return new String(readAllBytes(in), StandardCharsets.UTF_8);
    }

    private static byte[] readAllBytes(InputStream in) throws IOException {
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        copy(in, bo);
        return bo.toByteArray();
    }

    private static String orDefault(String v, String d) { return (v == null || v.isEmpty()) ? d : v; }

    private static Map<String, String> parseQuery(String raw) {
        Map<String, String> m = new HashMap<>();
        if (raw == null) return m;
        for (String kv : raw.split("&")) {
            int i = kv.indexOf('=');
            if (i <= 0) continue;
            try {
                m.put(URLDecoder.decode(kv.substring(0, i), "UTF-8"),
                        URLDecoder.decode(kv.substring(i + 1), "UTF-8"));
            } catch (Exception ignore) {}
        }
        return m;
    }
}