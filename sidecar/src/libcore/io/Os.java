package libcore.io;

import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.attribute.PosixFilePermission;
import java.util.HashSet;
import java.util.Set;

/** 极简 libcore.io.Os：把 Android 的 POSIX 调用映射到桌面 JVM */
public class Os {
    public void chmod(String path, int mode) throws ErrnoException {
        System.err.println("[os] chmod(" + path + ", 0" + Integer.toOctalString(mode) + ")");
        try { Files.setPosixFilePermissions(Paths.get(path), perms(mode)); }
        catch (Exception e) { throw new ErrnoException("chmod", 13, e); }
    }

    public void chmod(File file, int mode) throws ErrnoException { chmod(file.getAbsolutePath(), mode); }

    public void fchmod(java.io.FileDescriptor fd, int mode) { }

    public StructStat stat(String path) throws ErrnoException { return statOf(path, true); }
    public StructStat lstat(String path) throws ErrnoException { return statOf(path, false); }
    public StructStat fstat(java.io.FileDescriptor fd) throws ErrnoException { throw new ErrnoException("fstat", 9); }

    private StructStat statOf(String path, boolean follow) throws ErrnoException {
        try {
            Path p = Paths.get(path);
            if (!Files.exists(p)) throw new ErrnoException("stat", 2);
            long size = Files.size(p);
            int modeBits = 0;
            try {
                Set<PosixFilePermission> ps = Files.getPosixFilePermissions(p);
                if (Files.isDirectory(p)) modeBits |= 0040000;
                else modeBits |= 0100000;
                if (ps.contains(PosixFilePermission.OWNER_READ)) modeBits |= 0400;
                if (ps.contains(PosixFilePermission.OWNER_WRITE)) modeBits |= 0200;
                if (ps.contains(PosixFilePermission.OWNER_EXECUTE)) modeBits |= 0100;
                if (ps.contains(PosixFilePermission.GROUP_READ)) modeBits |= 040;
                if (ps.contains(PosixFilePermission.GROUP_WRITE)) modeBits |= 020;
                if (ps.contains(PosixFilePermission.GROUP_EXECUTE)) modeBits |= 010;
                if (ps.contains(PosixFilePermission.OTHERS_READ)) modeBits |= 04;
                if (ps.contains(PosixFilePermission.OTHERS_WRITE)) modeBits |= 02;
                if (ps.contains(PosixFilePermission.OTHERS_EXECUTE)) modeBits |= 01;
            } catch (Exception ignore) { modeBits |= 0100644; }
            long mtime = Files.getLastModifiedTime(p).toMillis() / 1000;
            return new StructStat(0L, 0L, modeBits, 1, 0, 0, 0L, size, mtime, mtime, mtime);
        } catch (ErrnoException e) { throw e; }
        catch (Exception e) { throw new ErrnoException("stat", 5, e); }
    }

    public boolean access(String path, int mode) { return Files.exists(Paths.get(path)); }
    public void mkdir(String path, int mode) throws ErrnoException {
        try { Files.createDirectories(Paths.get(path)); } catch (Exception e) { throw new ErrnoException("mkdir", 17, e); }
    }
    public void unlink(String path) throws ErrnoException {
        try { Files.deleteIfExists(Paths.get(path)); } catch (Exception e) { throw new ErrnoException("unlink", 13, e); }
    }
    public void rename(String oldPath, String newPath) throws ErrnoException {
        try { Files.move(Paths.get(oldPath), Paths.get(newPath)); } catch (Exception e) { throw new ErrnoException("rename", 13, e); }
    }
    public void chown(String path, int uid, int gid) { }
    public int umask(int mask) { return 022; }
    public String readlink(String path) throws ErrnoException {
        try { return Files.readSymbolicLink(Paths.get(path)).toString(); } catch (Exception e) { throw new ErrnoException("readlink", 22, e); }
    }
    public long getpid() { return ProcessHandle.current().pid(); }

    private static Set<PosixFilePermission> perms(int mode) {
        Set<PosixFilePermission> s = new HashSet<>();
        if ((mode & 0400) != 0) s.add(PosixFilePermission.OWNER_READ);
        if ((mode & 0200) != 0) s.add(PosixFilePermission.OWNER_WRITE);
        if ((mode & 0100) != 0) s.add(PosixFilePermission.OWNER_EXECUTE);
        if ((mode & 040) != 0) s.add(PosixFilePermission.GROUP_READ);
        if ((mode & 020) != 0) s.add(PosixFilePermission.GROUP_WRITE);
        if ((mode & 010) != 0) s.add(PosixFilePermission.GROUP_EXECUTE);
        if ((mode & 04) != 0) s.add(PosixFilePermission.OTHERS_READ);
        if ((mode & 02) != 0) s.add(PosixFilePermission.OTHERS_WRITE);
        if ((mode & 01) != 0) s.add(PosixFilePermission.OTHERS_EXECUTE);
        return s;
    }
}
