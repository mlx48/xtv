package xtvd;

import com.sun.net.httpserver.HttpServer;
import org.json.JSONObject;

import java.io.OutputStream;
import java.net.BindException;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** xtvd：本地 HTTP 桥，Swift 前端通过 127.0.0.1 调用 */
public class Main {
    public static void main(String[] args) throws Exception {
        int port = args.length > 0 ? Integer.parseInt(args[0]) : 8765;
        SpiderEngine engine = new SpiderEngine();
        HttpServer server;
        try {
            server = HttpServer.create(new InetSocketAddress("127.0.0.1", port), 64);
        } catch (BindException be) {
            // 端口占用以前是静默失败：进程直接死在启动阶段，App 侧只看到“启动失败”。
            System.err.println("[xtvd] 端口 " + port + " 已被占用（另一个 xtv 实例或残留 xtvd 进程）。");
            System.err.println("[xtvd] 处理：lsof -ti :" + port + " | xargs kill -9 后重试。");
            System.exit(2);
            return;
        }
        // 有界线程池 + CallerRuns 背压：避免几十个并发 /call 把内存打满
        server.setExecutor(new ThreadPoolExecutor(
                4, 4, 60, TimeUnit.SECONDS, new ArrayBlockingQueue<>(64),
                r -> {
                    Thread t = new Thread(r, "xtvd-http");
                    t.setDaemon(true);
                    return t;
                },
                new ThreadPoolExecutor.CallerRunsPolicy()));

        server.createContext("/health", ex -> {
            respond(ex, new JSONObject().put("ok", true).put("engine", "xtvd/1.0").toString());
        });

        server.createContext("/load", ex -> {
            try {
                JSONObject req = readBody(ex);
                String spider = req.optString("spider");
                engine.ensureLoader(spider);
                respond(ex, new JSONObject().put("ok", true).toString());
            } catch (Throwable t) {
                respond(ex, err(t));
            }
        });

        server.createContext("/call", ex -> {
            try {
                JSONObject req = readBody(ex);
                JSONObject site = req.optJSONObject("site");
                String result = engine.invoke(
                        req.optString("spider"),
                        site.optString("key"),
                        site.optString("api"),
                        site.optString("ext", null),
                        req.optString("method"),
                        req.optJSONObject("args") == null ? new JSONObject() : req.optJSONObject("args"));
                respond(ex, new JSONObject().put("ok", true).put("data", result).toString());
            } catch (Throwable t) {
                respond(ex, err(t));
            }
        });

        server.createContext("/prefs", ex -> {
            try {
                if ("GET".equalsIgnoreCase(ex.getRequestMethod())) {
                    String name = ex.getRequestURI().getQuery();
                    String pref = "NewWexFnw_preferences";
                    if (name != null && name.startsWith("name=")) pref = name.substring(5);
                    JSONObject out = new JSONObject();
                    for (java.util.Map.Entry<String, String> e : android.content.Context.dumpPrefs(pref).entrySet()) {
                        out.put(e.getKey(), e.getValue());
                    }
                    respond(ex, new JSONObject().put("ok", true).put("data", out).toString());
                } else {
                    JSONObject req = readBody(ex);
                    String pref = req.optString("name", "NewWexFnw_preferences");
                    String key = req.optString("key");
                    String value = req.optString("value", "");
                    if (key.isEmpty()) throw new IllegalArgumentException("缺少 key");
                    android.content.Context.prefs(pref).edit().putString(key, value).commit();
                    respond(ex, new JSONObject().put("ok", true).toString());
                }
            } catch (Throwable t) {
                respond(ex, err(t));
            }
        });

        server.createContext("/version", ex -> {
            respond(ex, "{\"ok\":true,\"build\":\"" + buildStamp() + "\"}");
        });

        server.createContext("/shutdown", ex -> {
            respond(ex, "{\"ok\":true}");
            new Thread(() -> {
                try { Thread.sleep(150); } catch (Throwable ignore) {}
                System.exit(0);
            }).start();
        });

        server.start();
        applyDefaults();
        System.out.println("xtvd listening on 127.0.0.1:" + port);
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            try { server.stop(0); } catch (Throwable ignore) {}
        }));
        // 播放代理：爬虫会把地址包成 127.0.0.1:9978/proxy?do=…&url=…
        ProxyServer.start();
    }

    /**
     * 桌面端没有 Go 多线程服务，网盘原画走的 thread proxy 必须用 Java 实现。
     * 只在用户没设过的时候补默认值，不动用户自己的选择。
     */
    /** jar 文件的修改时间，用来判断 App 里带的引擎和正在跑的是不是同一份 */
    static String buildStamp() {
        try {
            java.io.File f = new java.io.File(Main.class.getProtectionDomain().getCodeSource().getLocation().toURI());
            return String.valueOf(f.lastModified());
        } catch (Throwable t) {
            return "0";
        }
    }

    static void applyDefaults() {
        try {
            android.content.SharedPreferences sp = android.content.Context.prefs("NewWexFnw_preferences");
            if (!sp.contains("threadProxyMode")) sp.edit().putString("threadProxyMode", "java").commit();
            if (!sp.contains("pan.thread_proxy_mode")) sp.edit().putString("pan.thread_proxy_mode", "java").commit();
        } catch (Throwable t) {
            System.err.println("[prefs] applyDefaults 失败: " + t);
        }
    }

    static JSONObject readBody(com.sun.net.httpserver.HttpExchange ex) throws Exception {
        byte[] b = ex.getRequestBody().readAllBytes();
        return new JSONObject(new String(b, StandardCharsets.UTF_8));
    }

    static String err(Throwable t) {
        Throwable c = t;
        while (c.getCause() != null && c.getCause() != c) c = c.getCause();
        String msg = c.getClass().getSimpleName() + ": " + c.getMessage();
        System.err.println("[xtvd] " + msg);
        c.printStackTrace();
        return new JSONObject().put("ok", false).put("error", msg).toString();
    }

    static void respond(com.sun.net.httpserver.HttpExchange ex, String body) throws java.io.IOException {
        byte[] b = body.getBytes(StandardCharsets.UTF_8);
        ex.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        ex.sendResponseHeaders(200, b.length);
        try (OutputStream os = ex.getResponseBody()) { os.write(b); }
        ex.close();
    }
}