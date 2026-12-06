package xtvd;

import java.io.File;
import java.lang.reflect.Method;
import java.net.URL;
import java.net.URLClassLoader;

/** 临时探针：验证 wex Guard 的 native so 能否在 linux/arm64 JVM 里解密出爬虫 */
public class GuardProbe {
    static class ChildFirst extends URLClassLoader {
        ChildFirst(URL[] u, ClassLoader p) { super(u, p); }
        @Override
        protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
            synchronized (getClassLoadingLock(name)) {
                Class<?> c = findLoadedClass(name);
                if (c == null) {
                    if (name.startsWith("java.") || name.startsWith("javax.") || name.startsWith("jdk.") || name.startsWith("sun.")) {
                        c = getParent().loadClass(name);
                    } else {
                        try { c = findClass(name); } catch (ClassNotFoundException e1) {
                            try { c = getParent().loadClass(name); } catch (ClassNotFoundException e2) { System.err.println("[MISS] " + name); throw e2; }
                        }
                    }
                }
                if (resolve) resolveClass(c);
                return c;
            }
        }
    }

    public static void main(String[] args) throws Exception {
        String jar = args[0];
        String resDir = args[1];
        String className = args.length > 2 ? args[2] : "com.github.catvod.spider.WexAiGuaZiGuard";
        System.setProperty("xtvd.assets.dir", resDir);

        URL[] urls = { new File(jar).toURI().toURL(), new File(resDir).toURI().toURL() };
        ChildFirst cl = new ChildFirst(urls, GuardProbe.class.getClassLoader());
        System.out.println("Init 来源: " + cl.loadClass("com.github.catvod.spider.Init").getProtectionDomain().getCodeSource().getLocation());

        Class<?> initCls = cl.loadClass("com.github.catvod.spider.Init");
        Method init = null;
        for (Method m : initCls.getMethods()) if (m.getName().equals("init") && m.getParameterCount() == 1) { init = m; break; }
        init.invoke(null, new android.app.Application());
        System.out.println("[OK] Init.init 完成（native 库已 load）");

        Object loader = null;
        for (Method m : initCls.getMethods()) if (m.getName().equals("loader")) loader = m.invoke(null);
        System.out.println("[OK] 解密 loader = " + loader);
        if (loader == null) {
            if (System.getenv("XTV_HOLD") != null) { System.err.println("[hold] pid=" + ProcessHandle.current().pid()); try { Thread.sleep(600000); } catch (InterruptedException ignored) { } }
            return;
        }

        ClassLoader dcl = (ClassLoader) loader;
        if (args.length > 3) {
            dcl = new ChildFirst(new java.net.URL[]{ new java.io.File(args[3]).toURI().toURL() }, cl);
            System.err.println("[probe] 使用预转换 jar: " + args[3]);
        }
        Class<?> spiderCls = dcl.loadClass(className);
        System.out.println("[OK] 解密出类: " + spiderCls);
        Object spider = spiderCls.getDeclaredConstructor().newInstance();
        Method home = spiderCls.getMethod("homeContent", boolean.class);
        String result = (String) home.invoke(spider, true);
        System.out.println("[OK] homeContent 长度 = " + (result == null ? "null" : result.length()));
        System.out.println("---- 前 400 字 ----");
        System.out.println(result == null ? "null" : result.substring(0, Math.min(400, result.length())));
    }
}