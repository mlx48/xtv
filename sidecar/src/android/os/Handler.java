package android.os;

import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/**
 * 桌面环境的 Handler 桩：必须异步执行。
 * 同步 run 会让「延迟重试」类代码自递归，直接 StackOverflowError。
 */
public class Handler {
    private static final ScheduledExecutorService SCHEDULER;

    static {
        ScheduledThreadPoolExecutor ex = new ScheduledThreadPoolExecutor(2, r -> {
            Thread t = new Thread(r, "android-handler");
            t.setDaemon(true);
            return t;
        });
        ex.setRemoveOnCancelPolicy(true);
        SCHEDULER = ex;
    }

    public Handler() {}
    public Handler(Looper looper) {}

    public boolean post(Runnable r) {
        try { SCHEDULER.execute(r); } catch (Throwable ignore) {}
        return true;
    }

    public boolean postDelayed(Runnable r, long delayMillis) {
        try { SCHEDULER.schedule(r, Math.max(0, delayMillis), TimeUnit.MILLISECONDS); } catch (Throwable ignore) {}
        return true;
    }

    public void removeCallbacks(Runnable r) {}

    public void removeCallbacksAndMessages(Object token) {}

    public boolean sendMessage(Message msg) { return true; }

    public boolean sendEmptyMessage(int what) { return true; }

    public boolean sendEmptyMessageDelayed(int what, long delayMillis) { return true; }

    public Message obtainMessage() { return new Message(); }

    public Message obtainMessage(int what) { Message m = new Message(); m.what = what; return m; }

    public Message obtainMessage(int what, Object obj) { Message m = new Message(); m.what = what; m.obj = obj; return m; }

    public void handleMessage(Message msg) {}
}
