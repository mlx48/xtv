package xtvd;

import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Collections;
import java.util.HashSet;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Guard 源支持。
 *
 * 背景：wex 系 spider 包里 classes.dex 全是 ~180 字节的空壳类（XxxGuard），
 * 真实实现被 libDexNative.so 加密在 assets/wexshinidie.guard 里，运行时由 native 解密。
 * 该 so 只认 Android/Linux，桌面 macOS 无法加载。
 *
 * 解决：解密结果与日期无关（实测不同日期产物 md5 一致），所以离线解一次，
 * 产物作为 guard-spiders.jar 随 app 分发。此处只负责把它接进类加载链。
 */
public final class GuardSpiders {
    private static File jar;
    private static Set<String> classIndex;
    private static boolean probed;

    private GuardSpiders() { }

    /** 依次尝试：系统属性 → app 资源目录 → 工程 sidecar 目录 */
    public static synchronized File jar() {
        if (probed) return jar;
        probed = true;
        String prop = System.getProperty("xtvd.guard.jar");
        if (prop != null && !prop.isEmpty()) {
            File f = new File(prop);
            if (f.isFile()) { jar = f; return jar; }
        }
        // app 内：Contents/Resources/guard/guard-spiders.jar；开发态：sidecar/guard/guard-spiders.jar
        Path[] candidates = new Path[]{
                Paths.get(System.getProperty("user.dir"), "guard", "guard-spiders.jar"),
                Paths.get(System.getProperty("user.dir"), "..", "Resources", "guard", "guard-spiders.jar"),
                Paths.get("/Applications/xtv.app/Contents/Resources/guard/guard-spiders.jar")
        };
        for (Path p : candidates) {
            try {
                if (Files.isRegularFile(p)) { jar = p.toFile(); return jar; }
            } catch (Exception ignored) { }
        }
        return null;
    }

    public static synchronized Set<String> index() {
        if (classIndex != null) return classIndex;
        File f = jar();
        if (f == null) return Collections.emptySet();
        Set<String> set = new HashSet<>();
        try (ZipFile zf = new ZipFile(f)) {
            var en = zf.entries();
            while (en.hasMoreElements()) {
                ZipEntry e = en.nextElement();
                String n = e.getName();
                if (n.endsWith(".class")) set.add(n.substring(0, n.length() - 6).replace('/', '.'));
            }
        } catch (Exception e) {
            System.err.println("[guard] 读取索引失败: " + e);
        }
        classIndex = set;
        return classIndex;
    }

    /**
     * 把空壳类名映射到真实实现类名。
     * 例：com.github.catvod.spider.WexAiGuaZiGuard -> com.github.catvod.spider.WexAiGuaZi
     * 找不到对应实现时返回 null，调用方继续走原逻辑。
     */
    public static String resolve(String shellClass) {
        Set<String> idx = index();
        if (idx.isEmpty()) return null;
        if (idx.contains(shellClass)) return shellClass;
        if (shellClass.endsWith("Guard")) {
            String stripped = shellClass.substring(0, shellClass.length() - "Guard".length());
            if (idx.contains(stripped)) return stripped;
        }
        return null;
    }

    public static boolean available() { return jar() != null; }

    /** 调试用 */
    public static String describe() {
        File f = jar();
        return f == null ? "未找到 guard-spiders.jar" : f.getAbsolutePath() + "（" + index().size() + " 类）";
    }
}