package android.content.res;

import java.io.File;

public class AssetFileDescriptor {
    public final File file;
    public AssetFileDescriptor(File f) { this.file = f; }
    public long getLength() { return file.length(); }
    public long getStartOffset() { return 0; }
    public java.io.FileInputStream createInputStream() throws java.io.IOException { return new java.io.FileInputStream(file); }
    public void close() { }
}
