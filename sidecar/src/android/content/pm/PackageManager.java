package android.content.pm;

/** 极简 PackageManager：只满足爬虫查包信息 / 签名的情况 */
public class PackageManager {
    public static final int GET_META_DATA = 128;
    public static final int GET_SIGNATURES = 64;
    public static final int GET_SIGNING_CERTIFICATES = 134217728;

    public PackageInfo getPackageInfo(String packageName, int flags) throws NameNotFoundException {
        PackageInfo pi = new PackageInfo();
        if (packageName != null) pi.packageName = packageName;
        pi.applicationInfo = new ApplicationInfo();
        pi.applicationInfo.packageName = pi.packageName;
        pi.signatures = new Signature[]{ new Signature("0000000000000000") };
        return pi;
    }

    public ApplicationInfo getApplicationInfo(String packageName, int flags) throws NameNotFoundException {
        ApplicationInfo ai = new ApplicationInfo();
        if (packageName != null) ai.packageName = packageName;
        return ai;
    }

    public java.util.List<ApplicationInfo> getInstalledApplications(int flags) {
        return new java.util.ArrayList<>();
    }

    public static class NameNotFoundException extends Exception {
        public NameNotFoundException() { super("package not found"); }
        public NameNotFoundException(String s) { super(s); }
    }
}
