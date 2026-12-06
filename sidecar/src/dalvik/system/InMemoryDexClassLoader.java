package dalvik.system;

import java.io.File;

import java.net.URL;
import java.net.URLClassLoader;
import java.nio.ByteBuffer;
import java.nio.file.Files;

/**
 * Android 8+ 的内存 dex 加载器。
 * 桌面 JVM 不认 dex，这里在首次加载类时用 dex2jar 把内存里的 dex 转成 jar 再加载。
 */
public class InMemoryDexClassLoader extends ClassLoader {
    private final ByteBuffer[] buffers;
    private final ClassLoader parent;
    private ClassLoader delegate;

    public InMemoryDexClassLoader(ByteBuffer buffer, ClassLoader parent) {
        this(new ByteBuffer[]{buffer}, parent);
    }

    public InMemoryDexClassLoader(ByteBuffer[] buffers, ClassLoader parent) {
        super(parent);
        this.buffers = buffers;
        this.parent = parent;
        System.err.println("[dex] InMemoryDexClassLoader(" + buffers.length + " buffer, " + (buffers.length > 0 ? buffers[0].remaining() + " bytes" : "") + ")");
    }

    private synchronized ClassLoader delegate() {
        if (delegate != null) return delegate;
        try {
            File dir = Files.createTempDirectory("xtv-dex").toFile();
            URL[] urls = new URL[buffers.length];
            for (int i = 0; i < buffers.length; i++) {
                ByteBuffer buf = buffers[i].duplicate();
                File jar = new File(dir, "dex" + i + ".jar");
                com.googlecode.d2j.dex.Dex2jar.from(buf).skipDebug(true).topoLogicalSort().to(jar.toPath());
                urls[i] = jar.toURI().toURL();
            }
            delegate = new URLClassLoader(urls, parent);
            return delegate;
        } catch (Throwable t) {
            throw new RuntimeException("dex 转换失败: " + t, t);
        }
    }

    @Override
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
        Class<?> c = findLoadedClass(name);
        if (c == null) {
            if (name.startsWith("java.") || name.startsWith("javax.") || name.startsWith("jdk.") || name.startsWith("android.") || name.startsWith("dalvik.")) {
                c = parent.loadClass(name);
            } else {
                try { c = delegate().loadClass(name); } catch (ClassNotFoundException e) { c = parent.loadClass(name); }
            }
        }
        if (resolve) resolveClass(c);
        return c;
    }
}