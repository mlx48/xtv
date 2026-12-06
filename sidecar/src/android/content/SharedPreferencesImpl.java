package android.content;

import java.io.*;
import java.util.HashMap;
import java.util.Map;
import java.util.Properties;

public class SharedPreferencesImpl implements SharedPreferences {
    private final File file;
    private final Map<String, String> data = new HashMap<>();

    public SharedPreferencesImpl(File f) {
        this.file = f;
        if (f.exists()) {
            Properties p = new Properties();
            try (InputStream in = new FileInputStream(f)) {
                p.load(in);
                for (String k : p.stringPropertyNames()) data.put(k, p.getProperty(k));
            } catch (IOException ignore) {}
        }
    }

    private synchronized void save() {
        Properties p = new Properties();
        p.putAll(data);
        try (OutputStream out = new FileOutputStream(file)) { p.store(out, "xtv"); } catch (IOException ignore) {}
    }

    public Map<String, ?> getAll() { return new HashMap<>(data); }
    public String getString(String key, String def) {
        String v = data.getOrDefault(key, def);
        System.err.println("[prefs] getString(" + key + ") -> " + (v == null ? "null" : (v.length() > 40 ? v.substring(0, 40) + "…" : v)));
        return v;
    }
    public int getInt(String key, int def) { try { return Integer.parseInt(data.get(key)); } catch (Exception e) { return def; } }
    public long getLong(String key, long def) { try { return Long.parseLong(data.get(key)); } catch (Exception e) { return def; } }
    public float getFloat(String key, float def) { try { return Float.parseFloat(data.get(key)); } catch (Exception e) { return def; } }
    public boolean getBoolean(String key, boolean def) { String v = data.get(key); return v == null ? def : Boolean.parseBoolean(v); }
    public boolean contains(String key) { return data.containsKey(key); }

    public Editor edit() {
        return new Editor() {
            public Editor putString(String k, String v) { if (v == null) data.remove(k); else data.put(k, v); return this; }
            public Editor putInt(String k, int v) { data.put(k, String.valueOf(v)); return this; }
            public Editor putLong(String k, long v) { data.put(k, String.valueOf(v)); return this; }
            public Editor putFloat(String k, float v) { data.put(k, String.valueOf(v)); return this; }
            public Editor putBoolean(String k, boolean v) { data.put(k, String.valueOf(v)); return this; }
            public Editor remove(String k) { data.remove(k); return this; }
            public Editor clear() { data.clear(); return this; }
            public boolean commit() { save(); return true; }
            public void apply() { save(); }
        };
    }
}