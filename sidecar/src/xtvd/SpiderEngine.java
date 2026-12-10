package xtvd;

import com.googlecode.d2j.dex.Dex2jar;
import org.json.JSONObject;

import java.io.*;
import java.lang.reflect.Method;
import java.net.URI;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.file.*;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * xtvd 核心：下载 TVBox spider jar（dex 伪装）→ dex2jar 转换 → 反射调用 csp_ 爬虫。
 * 思路与 FreeBox 一致：桌面 JVM + Android 桩类，绕开 DexClassLoader。
 */
public class SpiderEngine {
    static final Path CACHE = Paths.get(System.getProperty("user.home"), "Library/Caches/xtv/spiders");
    static final String UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";
    /** 爬虫包缓存有效期，默认 7 天；嫌更新慢可 -Dxtvd.cacheTtlMs=… */
    static final long CACHE_TTL_MS = Long.getLong("xtvd.cacheTtlMs", 7L * 24 * 3600 * 1000);
    /** 单次调用的上限，默认 30s；可用 -Dxtvd.invokeTimeoutSec=… 覆盖 */
    static final int INVOKE_TIMEOUT_SEC = Integer.getInteger("xtvd.invokeTimeoutSec", 30);

    static class Loader {
        URLClassLoader cl;
        final Map<String, Object> instances = new ConcurrentHashMap<>();
        boolean initDone = false;
        boolean initOriginDone = false;
    }

    final Map<String, Loader> loaders = new ConcurrentHashMap<>();
    final Map<String, Object> loadLocks = new ConcurrentHashMap<>();
    /** 有界池：慢源不会把线程和内存吃光，满了直接快速失败 */
    final ExecutorService pool = new ThreadPoolExecutor(
            4, 4, 60, TimeUnit.SECONDS, new ArrayBlockingQueue<>(32),
            r -> {
                Thread t = new Thread(r, "xtvd-spider");
                t.setDaemon(true);
                return t;
            },
            new ThreadPoolExecutor.AbortPolicy());
    final android.content.Context ctx = new android.app.Application();

    public Loader ensureLoader(String spiderURL) throws Exception {
        String clean = cleanURL(spiderURL);
        validateURL(clean);
        Loader cached = loaders.get(clean);
        if (cached != null) return cached;

        Object lock = loadLocks.computeIfAbsent(clean, k -> new Object());
        synchronized (lock) {
            Loader again = loaders.get(clean);
            if (again != null) return again;

            Path dir = CACHE.resolve(md5(clean));
            Files.createDirectories(dir);
            Path raw = dir.resolve("spider.bin");
            Path meta = dir.resolve("meta.json");
            String expected = md5Suffix(spiderURL);
            boolean fresh = Files.exists(raw) && sizeOf(raw) > 0
                    && !expired(meta)
                    && (expected == null || expected.equalsIgnoreCase(md5File(raw)));
            if (!fresh) {
                try {
                    byte[] data = fetch(clean);
                    String got = md5Bytes(data);
                    if (expected != null && !got.equalsIgnoreCase(expected)) {
                        throw new IOException("spider 包 MD5 不匹配（期望 " + expected + "，实际 " + got + "）");
                    }
                    Files.write(raw, data, StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING, StandardOpenOption.WRITE);
                    // 包变了，旧的转换产物必须作废，否则一直用旧爬虫
                    try (DirectoryStream<Path> ds = Files.newDirectoryStream(dir, "converted*.jar")) {
                        for (Path p : ds) Files.deleteIfExists(p);
                    }
                    Files.writeString(meta, new JSONObject()
                            .put("url", clean).put("md5", got)
                            .put("fetchedAt", System.currentTimeMillis()).toString());
                } catch (IOException e) {
                    if (Files.exists(raw) && sizeOf(raw) > 0) {
                        System.err.println("[xtvd] 爬虫包更新失败，继续用本地缓存: " + e);
                    } else {
                        throw e;
                    }
                }
            }

            List<URL> jars = prepareJars(raw, dir);
            if (jars.isEmpty()) throw new IOException("spider 包里没有可用的 dex/class: " + clean);
            // Guard 源的真实实现放在随包的 guard-spiders.jar 里（原包里只有空壳类）
            java.io.File guardJar = GuardSpiders.jar();
            if (guardJar != null) jars.add(guardJar.toURI().toURL());

            Loader nl = new Loader();
            nl.cl = new ChildFirstLoader(jars.toArray(new URL[0]), SpiderEngine.class.getClassLoader());
            loaders.put(clean, nl);
            return nl;
        }
    }

    /** 空地址/非 http 地址直接拒绝：以前会拿空串做 MD5，缓存目录里躺一个 d41d8cd9… */
    static String validateURL(String u) throws IOException {
        if (u == null || u.trim().isEmpty()) throw new IOException("该源没有 spider 地址");
        String s = u.trim();
        if (!(s.startsWith("http://") || s.startsWith("https://")) || s.length() < 10) {
            throw new IOException("非法的 spider 地址：" + u);
        }
        return s;
    }

    /** 取 URL 里的 ;md5; 校验值，没有就返回 null */
    static String md5Suffix(String u) {
        if (u == null) return null;
        int i = u.indexOf(";md5;");
        if (i < 0) return null;
        String s = u.substring(i + 5).trim();
        int end = 0;
        while (end < s.length() && Character.digit(s.charAt(end), 16) >= 0) end++;
        return end >= 32 ? s.substring(0, 32) : null;
    }

    static boolean expired(Path meta) {
        if (!Files.exists(meta)) return true;
        try {
            JSONObject m = new JSONObject(Files.readString(meta));
            long at = m.optLong("fetchedAt", 0);
            return at <= 0 || System.currentTimeMillis() - at > CACHE_TTL_MS;
        } catch (Throwable t) {
            return true;
        }
    }

    static long sizeOf(Path p) {
        try { return Files.size(p); } catch (Exception e) { return 0; }
    }

    static String md5File(Path p) {
        try { return md5Bytes(Files.readAllBytes(p)); } catch (Exception e) { return ""; }
    }

    /** child-first：jar 自带的类优先（如 Init），缺失的基类/Android 类回退到宿主桩 */
    static class ChildFirstLoader extends URLClassLoader {
        ChildFirstLoader(URL[] urls, ClassLoader parent) { super(urls, parent); }
        @Override
        protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
            synchronized (getClassLoadingLock(name)) {
                Class<?> c = findLoadedClass(name);
                if (c == null) {
                    if (name.startsWith("java.") || name.startsWith("javax.") || name.startsWith("jdk.") || name.startsWith("sun.")) {
                        c = getParent().loadClass(name);
                    } else {
                        try { c = findClass(name); }
                        catch (ClassNotFoundException e) { c = getParent().loadClass(name); }
                    }
                }
                if (resolve) resolveClass(c);
                return c;
            }
        }
    }

    /** 去掉 ;md5;xxx 后缀 */
    static String cleanURL(String u) {
        if (u == null) return "";
        String s = u.trim();
        int i = s.indexOf(";md5;");
        return i > 0 ? s.substring(0, i).trim() : s;
    }

    static byte[] fetch(String url) throws IOException {
        java.net.HttpURLConnection c = (java.net.HttpURLConnection) URI.create(url).toURL().openConnection();
        c.setConnectTimeout(20000);
        c.setReadTimeout(60000);
        c.setRequestProperty("User-Agent", UA);
        c.setInstanceFollowRedirects(true);
        try (InputStream in = c.getInputStream(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            in.transferTo(out);
            return out.toByteArray();
        }
    }

    /** dex / zip(dex) / jar(class) 三种形态统一转成标准 jar URL 列表 */
    static List<URL> prepareJars(Path raw, Path dir) throws Exception {
        List<URL> result = new ArrayList<>();
        byte[] head = new byte[4];
        try (InputStream in = Files.newInputStream(raw)) { in.read(head); }
        String magic = new String(head, 0, 3, "ASCII");

        if (magic.equals("dex")) {
            Path out = dir.resolve("converted.jar");
            if (!Files.exists(out)) Dex2jar.from(raw.toFile()).to(out);
            result.add(out.toUri().toURL());
            return result;
        }
        if (head[0] == 'P' && head[1] == 'K') {
            boolean hasDex = false, hasClass = false;
            try (ZipFile zf = new ZipFile(raw.toFile())) {
                Enumeration<? extends ZipEntry> en = zf.entries();
                while (en.hasMoreElements()) {
                    String n = en.nextElement().getName();
                    if (n.endsWith(".dex")) hasDex = true;
                    if (n.endsWith(".class")) hasClass = true;
                }
                if (hasDex) {
                    en = zf.entries();
                    int idx = 0;
                    while (en.hasMoreElements()) {
                        ZipEntry e = en.nextElement();
                        if (!e.getName().endsWith(".dex")) continue;
                        Path dexFile = dir.resolve("classes" + (idx++) + ".dex");
                        try (InputStream in = zf.getInputStream(e)) { Files.copy(in, dexFile, StandardCopyOption.REPLACE_EXISTING); }
                        Path out = dir.resolve("converted" + (idx - 1) + ".jar");
                        if (!Files.exists(out)) Dex2jar.from(dexFile.toFile()).to(out);
                        result.add(out.toUri().toURL());
                    }
                }
                if (hasClass) result.add(raw.toUri().toURL());
            }
            return result;
        }
        throw new IOException("无法识别的 spider 格式（头: " + Arrays.toString(head) + "）");
    }

    /** 调用 spider 方法，返回 TVBox 标准 JSON 字符串 */
    public String invoke(String spiderURL, String key, String api, String ext, String method, JSONObject args) throws Exception {
        if (spiderURL == null || spiderURL.isEmpty()) throw new IllegalStateException("该源没有 spider jar 配置");
        if (api == null || api.isEmpty()) throw new IllegalStateException("该源没有 api 配置");
        Loader l = ensureLoader(spiderURL);
        String shellName = "com.github.catvod.spider." + api.substring(Math.min(4, api.length()));
        String resolved = GuardSpiders.resolve(shellName);
        final String className = resolved != null ? resolved : shellName;
        final boolean guardMode = !className.equals(shellName);

        Future<String> f;
        try {
            f = pool.submit(() -> {
            Object spider = l.instances.get(key);
            if (spider == null) {
                // 空壳类依赖 Init.init 里的 DexNative 解密；真实实现类不需要，且调了会崩
                if (!guardMode && !l.initDone) {
                    try {
                        Class<?> init = l.cl.loadClass("com.github.catvod.spider.Init");
                        for (Method m : init.getMethods()) {
                            if (m.getName().equals("init") && m.getParameterCount() == 1) {
                                m.invoke(null, ctx);
                                break;
                            }
                        }
                    } catch (Throwable t) { System.err.println("[xtvd] Init.init 失败: " + t); }
                    l.initDone = true;
                }
                // 真实实现类走 InitOrigin：它只用 c 字段拿 context。
                // 不调 init()——那会拉起 ProxyOrigin / LoadNiMa 等 native 依赖。
                if (guardMode && !l.initOriginDone) {
                    try {
                        Class<?> io = l.cl.loadClass("com.github.catvod.spider.InitOrigin");
                        Object inst = io.getMethod("get").invoke(null);
                        java.lang.reflect.Field cf = io.getField("c");
                        cf.set(inst, ctx);
                        System.err.println("[xtvd] InitOrigin.context 已注入");
                    } catch (Throwable t) { System.err.println("[xtvd] InitOrigin 注入失败: " + t); }
                    l.initOriginDone = true;
                    // AppV7 系列站点依赖这份远程配置（api.txt 等），TVBox 由 Init 触发，
                    // 这里单独拉一次；失败不影响其它站点。
                    try {
                        Class<?> cfg = l.cl.loadClass("com.github.catvod.spider.merge.b0.f");
                        cfg.getMethod("h").invoke(null);
                        System.err.println("[xtvd] AppV7 远程配置已初始化");
                    } catch (Throwable t) {
                        Throwable c = t.getCause() != null ? t.getCause() : t;
                        System.err.println("[xtvd] AppV7 远程配置初始化失败: " + c);
                        c.printStackTrace();
                    }
                }
                Class<?> cls = l.cl.loadClass(className);
                spider = cls.getDeclaredConstructor().newInstance();
                callInit(spider, ext);
                l.instances.put(key, spider);
            }
            return callMethod(spider, method, args);
            });
        } catch (RejectedExecutionException ree) {
            throw new IOException("解析线程忙（同时最多 4 个），请稍后重试");
        }
        int timeoutSec = timeoutFor(method);
        try {
            return f.get(timeoutSec, TimeUnit.SECONDS);
        } catch (TimeoutException te) {
            f.cancel(true);
            throw new IOException("爬虫调用超时（" + timeoutSec + "s）：" + api + "." + method);
        } catch (ExecutionException ee) {
            Throwable c = ee.getCause();
            while (c.getCause() != null && c.getCause() != c) c = c.getCause();
            System.err.println("[xtvd] invoke 失败 " + api + "." + method + ":");
            ee.getCause().printStackTrace();
            throw new IOException(c.getClass().getSimpleName() + ": " + c.getMessage(), c);
        }
    }

    static void callInit(Object spider, String ext) {
        for (Method m : spider.getClass().getMethods()) {
            if (!m.getName().equals("init")) continue;
            Class<?>[] p = m.getParameterTypes();
            try {
                if (p.length == 2) { m.invoke(spider, new android.app.Application(), ext == null ? "" : ext); return; }
                if (p.length == 1 && p[0] == String.class) { m.invoke(spider, ext == null ? "" : ext); return; }
                if (p.length == 1) { m.invoke(spider, new android.app.Application()); return; }
                if (p.length == 0) { m.invoke(spider); return; }
            } catch (Throwable t) {
                System.err.println("[xtvd] init(" + p.length + ") 抛异常: " + t);
                t.printStackTrace();
            }
        }
    }

    static String callMethod(Object spider, String method, JSONObject a) throws Exception {
        for (Method m : spider.getClass().getMethods()) {
            if (!m.getName().equals(method)) continue;
            Class<?>[] p = m.getParameterTypes();
            Object[] argv = new Object[p.length];
            boolean ok = true;
            for (int i = 0; i < p.length; i++) {
                Class<?> t = p[i];
                if (t == boolean.class || t == Boolean.class) {
                    argv[i] = a.optBoolean(i == 0 ? "filter" : "quick", false);
                    if (method.equals("searchContent") && i == 1) argv[i] = a.optBoolean("quick", false);
                    if (method.equals("homeContent")) argv[i] = a.optBoolean("filter", true);
                    if (method.equals("categoryContent") && i == 2) argv[i] = a.optBoolean("filter", true);
                } else if (t == String.class) {
                    if (method.equals("categoryContent")) argv[i] = i == 0 ? a.optString("tid") : a.optString("pg", "1");
                    else if (method.equals("searchContent")) argv[i] = a.optString("key");
                    else if (method.equals("playerContent")) argv[i] = i == 0 ? a.optString("flag") : a.optString("id");
                    else argv[i] = a.optString("id", "");
                } else if (List.class.isAssignableFrom(t)) {
                    if (method.equals("detailContent")) {
                        List<String> ids = new ArrayList<>();
                        Object ido = a.opt("ids");
                        if (ido instanceof org.json.JSONArray) {
                            for (Object o : (org.json.JSONArray) ido) ids.add(String.valueOf(o));
                        } else if (ido != null) {
                            ids.add(String.valueOf(ido));
                        }
                        argv[i] = ids;
                    } else {
                        List<String> vf = new ArrayList<>();
                        if (a.has("vipFlags")) for (Object o : a.optJSONArray("vipFlags")) vf.add(String.valueOf(o));
                        argv[i] = vf;
                    }
                } else if (Map.class.isAssignableFrom(t)) {
                    Map<String, String> ex = new HashMap<>();
                    JSONObject eo = a.optJSONObject("extend");
                    if (eo != null) for (String k : eo.keySet()) ex.put(k, eo.optString(k));
                    argv[i] = ex;
                } else if (t == int.class || t == Integer.class) {
                    argv[i] = a.optInt("pg", 1);
                } else { ok = false; break; }
            }
            if (!ok) continue;
            Object r = m.invoke(spider, argv);
            return r == null ? "{}" : r.toString();
        }
        throw new NoSuchMethodException(spider.getClass().getName() + " 没有可匹配的方法 " + method);
    }

    static String md5(String s) throws Exception {
        MessageDigest md = MessageDigest.getInstance("MD5");
        byte[] d = md.digest(s.getBytes("UTF-8"));
        StringBuilder sb = new StringBuilder();
        for (byte b : d) sb.append(String.format("%02x", b));
        return sb.toString();
    }

    static String md5Bytes(byte[] data) {
        try {
            MessageDigest md = MessageDigest.getInstance("MD5");
            byte[] d = md.digest(data);
            StringBuilder sb = new StringBuilder();
            for (byte b : d) sb.append(String.format("%02x", b));
            return sb.toString();
        } catch (Exception e) {
            return "";
        }
    }

    /** 不同方法给的预算不同：播放地址要快，搜索可略慢 */
    static int timeoutFor(String method) {
        if (method == null) return INVOKE_TIMEOUT_SEC;
        switch (method) {
            case "playerContent": return Math.min(INVOKE_TIMEOUT_SEC, 20);
            case "searchContent": return Math.min(INVOKE_TIMEOUT_SEC, 25);
            default: return INVOKE_TIMEOUT_SEC;
        }
    }
}