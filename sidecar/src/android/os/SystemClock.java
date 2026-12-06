package android.os;

public class SystemClock {
    public static long elapsedRealtime() { return System.nanoTime() / 1_000_000; }
    public static long uptimeMillis() { return System.nanoTime() / 1_000_000; }
    public static long currentThreadTimeMillis() { return System.currentTimeMillis(); }
    public static void sleep(long ms) { try { Thread.sleep(ms); } catch (InterruptedException ignore) {} }
}