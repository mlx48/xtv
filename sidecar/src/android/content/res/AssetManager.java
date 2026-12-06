package android.content.res;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;

/** 极简 AssetManager：把 assets/ 目录映射成 Android 的资源读取语义 */
public class AssetManager {
    private static Path base() {
        String p = System.getProperty("xtvd.assets.dir");
        if (p != null && !p.isEmpty()) return Paths.get(p);
        return Paths.get(System.getProperty("user.dir"), "assets");
    }

    public InputStream open(String fileName) throws IOException {
        System.err.println("[assets] open(" + fileName + ") base=" + base());
        InputStream in = openIfExists(fileName);
        if (in == null) throw new IOException("File not found: " + fileName);
        return in;
    }

    public InputStream open(String fileName, int accessMode) throws IOException { return open(fileName); }

    private InputStream openIfExists(String fileName) {
        try {
            Path b = base();
            Path[] candidates = { b.resolve(fileName), b.resolve("assets").resolve(fileName), b.getParent() == null ? b.resolve(fileName) : b.getParent().resolve("assets").resolve(fileName) };
            for (Path c : candidates) if (Files.isRegularFile(c)) return new FileInputStream(c.toFile());
            // 再兜底：classpath 资源
            InputStream cp = AssetManager.class.getClassLoader().getResourceAsStream("assets/" + fileName);
            if (cp != null) return cp;
            return null;
        } catch (Exception e) {
            return null;
        }
    }

    public String[] list(String path) {
        try {
            Path dir = base().resolve(path);
            if (!Files.isDirectory(dir)) dir = base().resolve("assets").resolve(path);
            if (!Files.isDirectory(dir)) return new String[0];
            List<String> out = new ArrayList<>();
            try (java.util.stream.Stream<Path> s = Files.list(dir)) {
                s.forEach(p -> out.add(p.getFileName().toString()));
            }
            return out.toArray(new String[0]);
        } catch (Exception e) {
            return new String[0];
        }
    }

    public AssetFileDescriptor openFd(String fileName) throws IOException { throw new IOException("openFd unsupported"); }
    public void close() { }
}