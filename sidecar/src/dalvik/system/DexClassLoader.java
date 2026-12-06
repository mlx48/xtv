package dalvik.system;

import java.io.File;
import java.net.URL;
import java.net.URLClassLoader;
import java.util.ArrayList;
import java.util.List;

/**
 * Android 的 DexClassLoader。桌面 JVM 不认 dex，
 * 因此这里把 dex 先用 dex2jar 转成 jar 再挂到 URLClassLoader 上；jar/zip 直接透传。
 */
public class DexClassLoader extends ClassLoader {
    private final String[] paths;
    private final ClassLoader parent;
    private URLClassLoader delegate;

    public DexClassLoader(String dexPath, String optimizedDirectory, String librarySearchPath, ClassLoader parent) {
        super(parent);
        this.paths = dexPath.split(File.pathSeparator);
        this.parent = parent;
        System.err.println("[dex] DexClassLoader(" + dexPath + ")");
        String keep = System.getProperty("xtvd.keepdex");
        if (keep != null) {
            try {
                java.io.File src = new File(dexPath);
                java.io.File dst = new File(keep, "keep_" + System.nanoTime() + "_" + src.getName());
                java.nio.file.Files.copy(src.toPath(), dst.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
                System.err.println("[dex] 已留存 " + dst);
            } catch (Exception e) { System.err.println("[dex] 留存失败 " + e); }
        }
    }

    private synchronized URLClassLoader delegate() {
        if (delegate != null) return delegate;
        List<URL> urls = new ArrayList<>();
        try {
            java.nio.file.Path work = java.nio.file.Files.createTempDirectory("xtv-dexloader");
            int i = 0;
            for (String raw : paths) {
                if (raw == null || raw.isEmpty()) continue;
                File f = new File(raw);
                if (!f.exists()) continue;
                String name = f.getName().toLowerCase();
                if (name.endsWith(".jar") || name.endsWith(".zip") || name.endsWith(".apk")) {
                    urls.add(f.toURI().toURL());
                } else {
                    File jar = new File(work.toFile(), "entry" + (i++) + ".jar");
                    com.googlecode.d2j.dex.Dex2jar.from(f).skipDebug(true).topoLogicalSort().to(jar.toPath());
                    urls.add(jar.toURI().toURL());
                }
            }
            delegate = new URLClassLoader(urls.toArray(new URL[0]), parent);
        } catch (Throwable t) {
            throw new RuntimeException("dex 转换失败: " + t, t);
        }
        return delegate;
    }

    @Override
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
        if (name.startsWith("java.") || name.startsWith("javax.") || name.startsWith("jdk.") || name.startsWith("sun.")
                || name.startsWith("android.") || name.startsWith("dalvik.")) {
            Class<?> c = parent.loadClass(name);
            if (resolve) resolveClass(c);
            return c;
        }
        synchronized (getClassLoadingLock(name)) {
            Class<?> c = findLoadedClass(name);
            if (c == null) {
                try { c = delegate().loadClass(name); }
                catch (Throwable e) {
                    System.err.println("[dex] loadClass 失败 " + name + " -> " + e);
                    c = parent.loadClass(name);
                }
            }
            System.err.println("[dex] loadClass " + name + " -> " + (c == null ? "null" : "ok"));
            if (resolve) resolveClass(c);
            return c;
        }
    }

    @Override
    public java.util.Enumeration<URL> getResources(String name) throws java.io.IOException {
        return delegate().getResources(name);
    }

    @Override
    public java.io.InputStream getResourceAsStream(String name) {
        return delegate().getResourceAsStream(name);
    }
}