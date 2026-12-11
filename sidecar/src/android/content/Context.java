package android.content;

import java.io.File;
import java.nio.file.Paths;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

public class Context {
    private static final File BASE = Paths.get(System.getProperty("user.home"), "Library/Caches/xtv/appdata").toFile();
    private static final Map<String, SharedPreferences> PREFS = new ConcurrentHashMap<>();

    public Context() { BASE.mkdirs(); }

    public File getCacheDir() { File f = new File(BASE, "cache"); f.mkdirs(); System.err.println("[ctx] getCacheDir -> " + f); return f; }
    public File getFilesDir() { File f = new File(BASE, "files"); f.mkdirs(); return f; }
    public File getCodeCacheDir() { File f = new File(BASE, "code_cache"); f.mkdirs(); System.err.println("[ctx] getCodeCacheDir -> " + f); return f; }
    public File getDir(String name, int mode) { File f = new File(BASE, name); f.mkdirs(); return f; }
    public File getExternalCacheDir() { return getCacheDir(); }
    public File getExternalFilesDir(String type) { return getFilesDir(); }
    public Context getApplicationContext() { return this; }
    public ClassLoader getClassLoader() {
        System.err.println("[ctx] getClassLoader");
        ClassLoader sys = Context.class.getClassLoader();
        String resDir = System.getProperty("xtvd.assets.dir");
        if (resDir != null) {
            try {
                java.io.File dir = new java.io.File(resDir);
                java.net.URL[] urls = dir.isDirectory()
                        ? new java.net.URL[]{dir.toURI().toURL(), new java.io.File(dir, "assets").toURI().toURL()}
                        : new java.net.URL[]{dir.toURI().toURL()};
                return new java.net.URLClassLoader(urls, sys);
            } catch (Exception ignored) { }
        }
        return sys;
    }
    public String getPackageName() { System.err.println("[ctx] getPackageName"); return "com.github.catvod.xtv"; }
    public SharedPreferences getSharedPreferences(String name, int mode) {
        System.err.println("[ctx] getSharedPreferences(" + name + ")");
        return PREFS.computeIfAbsent(name, k -> new SharedPreferencesImpl(new File(BASE, k + ".prefs")));
    }

    /** 供引擎 /prefs 接口写入：与爬虫共享同一份缓存实例 */
    public static SharedPreferences prefs(String name) {
        return PREFS.computeIfAbsent(name, k -> new SharedPreferencesImpl(new File(BASE, k + ".prefs")));
    }

    public static java.util.Map<String, String> dumpPrefs(String name) {
        java.util.Map<String, String> out = new java.util.LinkedHashMap<>();
        for (java.util.Map.Entry<String, ?> e : prefs(name).getAll().entrySet()) {
            out.put(e.getKey(), String.valueOf(e.getValue()));
        }
        return out;
    }
    public Object getSystemService(String name) { return null; }

    /** 爬虫常读 ApplicationInfo.metaData 里的授权信息；支持在 appdata/appmeta.properties 里补 */
    private static android.content.pm.ApplicationInfo APPINFO;
    public android.content.pm.ApplicationInfo getApplicationInfo() {
        if (APPINFO != null) return APPINFO;
        android.content.pm.ApplicationInfo ai = new android.content.pm.ApplicationInfo();
        ai.packageName = "com.github.catvod.xtv";
        ai.processName = ai.packageName;
        ai.sourceDir = BASE.getAbsolutePath();
        ai.dataDir = BASE.getAbsolutePath();
        android.os.Bundle md = new android.os.Bundle();
        File f = new File(BASE, "appmeta.properties");
        if (f.exists()) {
            java.util.Properties p = new java.util.Properties();
            try (java.io.InputStream in = new java.io.FileInputStream(f)) {
                p.load(in);
                for (String k : p.stringPropertyNames()) md.putString(k, p.getProperty(k));
            } catch (java.io.IOException ignore) { }
        }
        ai.metaData = md;
        APPINFO = ai;
        return ai;
    }

    public android.content.pm.PackageManager getPackageManager() {
        if (PKG == null) PKG = new android.content.pm.PackageManager();
        return PKG;
    }
    private static android.content.pm.PackageManager PKG;
    private final android.content.res.AssetManager assets = new android.content.res.AssetManager();
    public android.content.res.AssetManager getAssets() { System.err.println("[ctx] getAssets"); return assets; }
    public android.content.res.Resources getResources() { return null; }
    public String getString(int resId) { return ""; }
}