package android.app;

import android.content.Context;
import android.os.Bundle;

public class Application extends Context {
    public Application() { System.err.println("[app] Application ctor"); }

    public void onCreate() { }

    public interface ActivityLifecycleCallbacks {
        void onActivityCreated(Activity activity, Bundle savedInstanceState);
        void onActivityStarted(Activity activity);
        void onActivityResumed(Activity activity);
        void onActivityPaused(Activity activity);
        void onActivityStopped(Activity activity);
        void onActivitySaveInstanceState(Activity activity, Bundle outState);
        void onActivityDestroyed(Activity activity);
    }

    public void registerActivityLifecycleCallbacks(ActivityLifecycleCallbacks cb) {
        System.err.println("[app] registerActivityLifecycleCallbacks " + cb.getClass().getName());
    }

    public void unregisterActivityLifecycleCallbacks(ActivityLifecycleCallbacks cb) { }
}