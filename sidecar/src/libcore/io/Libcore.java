package libcore.io;

/** 对应 Android 的 libcore.io.Libcore，native 代码会反射拿 os 字段做 chmod/stat */
public final class Libcore {
    public static final Os os = new Os();
    private Libcore() { }
}
