package com.yuncan.clashctl;

import android.os.Binder;
import android.os.Parcel;
import android.os.Process;
import android.os.RemoteException;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

/**
 * 由 Shizuku 服务端在独立进程中加载的 Binder（uid 为 shell 或 root）。
 * 只暴露一个功能：执行一条 shell 命令并返回退出码。约定的事务码见 {@link #TRANSACT_RUN}。
 */
public class ShellService extends Binder {

    static final String DESCRIPTOR = "com.yuncan.clashctl.IShell";
    static final int TRANSACT_RUN = 1;
    /** Shizuku 约定：收到该事务码时服务需自行退出。 */
    static final int TRANSACT_DESTROY = 16777115;

    public ShellService() {}

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
        if (code == TRANSACT_DESTROY) {
            if (reply != null) reply.writeNoException();
            Process.killProcess(Process.myPid());
            return true;
        }
        data.enforceInterface(DESCRIPTOR);
        String cmd = data.readString();
        int exit = exec(cmd);
        if (reply != null) {
            reply.writeNoException();
            reply.writeInt(exit);
        }
        return true;
    }

    private static int exec(String cmd) {
        try {
            java.lang.Process p = new ProcessBuilder("sh", "-c", cmd).redirectErrorStream(true).start();
            drain(p.getInputStream());
            return p.waitFor();
        } catch (Exception e) {
            return -1;
        }
    }

    private static void drain(InputStream in) {
        try (InputStream s = in; ByteArrayOutputStream ignore = new ByteArrayOutputStream()) {
            byte[] buf = new byte[2048];
            while (s.read(buf) > 0) ignore.write(buf, 0, 0);
        } catch (Exception ignore) {
        }
    }
}
