package android.os;

import java.util.HashMap;

/** 极简 Bundle：当作一个可读写的键值袋 */
public class Bundle {
    private final HashMap<String, Object> map = new HashMap<>();

    public Bundle() { }
    public Bundle(android.os.Bundle other) { if (other != null) map.putAll(other.map); }

    public void putString(String k, String v) { map.put(k, v); }
    public void putInt(String k, int v) { map.put(k, v); }
    public void putLong(String k, long v) { map.put(k, v); }
    public void putBoolean(String k, boolean v) { map.put(k, v); }
    public void putSerializable(String k, java.io.Serializable v) { map.put(k, v); }
    public void putBundle(String k, Bundle v) { map.put(k, v); }

    public String getString(String k) { Object o = map.get(k); return o instanceof String ? (String) o : null; }
    public String getString(String k, String def) { String s = getString(k); return s == null ? def : s; }
    public int getInt(String k) { return getInt(k, 0); }
    public int getInt(String k, int def) { Object o = map.get(k); return o instanceof Integer ? (Integer) o : def; }
    public long getLong(String k) { Object o = map.get(k); return o instanceof Long ? (Long) o : 0L; }
    public boolean getBoolean(String k) { Object o = map.get(k); return o instanceof Boolean && (Boolean) o; }
    public boolean getBoolean(String k, boolean def) { Object o = map.get(k); return o instanceof Boolean ? (Boolean) o : def; }
    public Bundle getBundle(String k) { Object o = map.get(k); return o instanceof Bundle ? (Bundle) o : null; }

    public boolean containsKey(String k) { return map.containsKey(k); }
    public java.util.Set<String> keySet() { return map.keySet(); }
    public int size() { return map.size(); }
    public void remove(String k) { map.remove(k); }
    public void clear() { map.clear(); }
}
