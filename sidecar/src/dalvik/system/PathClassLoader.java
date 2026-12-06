package dalvik.system;

public class PathClassLoader extends DexClassLoader {
    public PathClassLoader(String dexPath, ClassLoader parent) { super(dexPath, null, null, parent); }
    public PathClassLoader(String dexPath, String librarySearchPath, ClassLoader parent) { super(dexPath, null, librarySearchPath, parent); }
}