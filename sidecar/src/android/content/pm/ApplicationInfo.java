package android.content.pm;

import android.os.Bundle;

/** 极简 ApplicationInfo：给爬虫读包名、版本、metaData 用 */
public class ApplicationInfo {
    public String packageName = "com.github.catvod.xtv";
    public String processName = "com.github.catvod.xtv";
    public String className = "android.app.Application";
    public String sourceDir = "";
    public String publicSourceDir = "";
    public String dataDir = "";
    public String nativeLibraryDir = "";
    public String versionName = "3.1.0";
    public int versionCode = 310;
    public int targetSdkVersion = 30;
    public int minSdkVersion = 21;
    public int uid = 10086;
    public int flags = 0;
    public Bundle metaData;
    public int[] gids;
}