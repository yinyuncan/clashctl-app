package com.yuncan.clashctl;

import android.app.AlertDialog;
import android.app.ProgressDialog;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import android.widget.Toast;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

import rikka.shizuku.Shizuku;

/**
 * 通过 Shizuku 执行一次 {@code pm grant}，让本 App 获得 WRITE_SECURE_SETTINGS。
 * 授权成功后即可脱离 Shizuku，直接用开关和磁贴。
 */
final class ShizukuGrant {

    private static final String SHIZUKU_PKG = "moe.shizuku.privileged.api";
    private static final int REQ_PERMISSION = 1001;

    private static final ComponentName SERVICE =
            new ComponentName("com.yuncan.clashctl", "com.yuncan.clashctl.ShellService");

    private static final Object LOCK = new Object();
    private static IBinder remote;
    private static CountDownLatch connected = new CountDownLatch(1);
    private static boolean listenersRegistered;

    private static MainActivity boundActivity;

    private static final Shizuku.OnBinderReceivedListener BINDER_RECEIVED = () -> {
        MainActivity a = boundActivity;
        if (a != null) a.runOnUiThread(a::refresh);
    };

    private static final Shizuku.OnBinderDeadListener BINDER_DEAD = () -> {
        synchronized (LOCK) {
            remote = null;
            connected = new CountDownLatch(1);
        }
    };

    private static final Shizuku.OnRequestPermissionResultListener PERM_RESULT = (code, result) -> {
        final MainActivity a = boundActivity;
        if (a == null || code != REQ_PERMISSION) return;
        a.runOnUiThread(() -> {
            if (result == PackageManager.PERMISSION_GRANTED) {
                runGrant(a);
            } else {
                Toast.makeText(a, "请在 Shizuku 里允许「Clash控制」使用权限", Toast.LENGTH_LONG).show();
            }
        });
    };

    private ShizukuGrant() {}

    static void release() {
        boundActivity = null;
    }

    static void init(MainActivity a) {
        boundActivity = a;
        if (!listenersRegistered) {
            listenersRegistered = true;
            Shizuku.addBinderReceivedListenerSticky(BINDER_RECEIVED);
            Shizuku.addBinderDeadListener(BINDER_DEAD);
            Shizuku.addRequestPermissionResultListener(PERM_RESULT);
        }
    }

    static void start(final MainActivity a) {
        boundActivity = a;
        if (!Shizuku.pingBinder()) {
            new AlertDialog.Builder(a)
                    .setTitle("未连接到 Shizuku")
                    .setMessage("请先打开 Shizuku 并启动服务（「通过无线调试启动」），然后再回来点「一键授权」。")
                    .setPositiveButton("打开 Shizuku", (d, w) -> openShizuku(a))
                    .setNegativeButton("取消", null)
                    .show();
            return;
        }
        if (Shizuku.isPreV11()) {
            Toast.makeText(a, "Shizuku 版本过旧，请升级", Toast.LENGTH_LONG).show();
            return;
        }
        if (Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED) {
            Shizuku.requestPermission(REQ_PERMISSION);
            return;
        }
        runGrant(a);
    }

    private static void openShizuku(MainActivity a) {
        Intent launch = a.getPackageManager().getLaunchIntentForPackage(SHIZUKU_PKG);
        if (launch != null) a.startActivity(launch);
        else Toast.makeText(a, "未找到 Shizuku", Toast.LENGTH_SHORT).show();
    }

    private static void runGrant(final MainActivity a) {
        final ProgressDialog pd = ProgressDialog.show(a, null, "正在通过 Shizuku 授权...", true, false);
        new Thread(() -> {
            String err = null;
            try {
                String cmd = "pm grant " + a.getPackageName() + " android.permission.WRITE_SECURE_SETTINGS";
                int exit = exec(a, cmd);
                if (exit != 0 && !ProxyStore.isGranted(a)) {
                    err = "命令退出码 " + exit;
                }
            } catch (Exception e) {
                err = e.getMessage() != null ? e.getMessage() : e.getClass().getSimpleName();
            }
            final String error = err;
            a.runOnUiThread(() -> {
                pd.dismiss();
                a.refresh();
                if (ProxyStore.isGranted(a)) {
                    Toast.makeText(a, "授权成功，以后不再需要 Shizuku", Toast.LENGTH_LONG).show();
                } else {
                    new AlertDialog.Builder(a)
                            .setTitle("授权失败")
                            .setMessage("通过 Shizuku 执行授权未生效" + (error == null ? "" : "：" + error)
                                    + "。\n请确认 Shizuku 正在运行，且已在 Shizuku 里允许本应用。")
                            .setPositiveButton("确定", null)
                            .show();
                }
            });
        }, "clashctl-shizuku").start();
    }

    /** 绑定 Shizuku 用户服务并执行一条命令，阻塞直到返回退出码。 */
    private static int exec(Context c, String cmd) throws Exception {
        IBinder b;
        CountDownLatch latch;
        synchronized (LOCK) {
            if (remote == null || !remote.pingBinder()) {
                remote = null;
                connected = new CountDownLatch(1);
                Shizuku.bindUserService(
                        new Shizuku.UserServiceArgs(SERVICE)
                                .processNameSuffix("shell")
                                .daemon(false)
                                .version(1),
                        CONN);
            }
            b = remote;
            latch = connected;
        }
        if (b == null) {
            if (!latch.await(15, TimeUnit.SECONDS)) {
                throw new RemoteException("连接 Shizuku 服务超时");
            }
            synchronized (LOCK) {
                b = remote;
            }
            if (b == null) throw new RemoteException("未能连接 Shizuku 服务");
        }

        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(ShellService.DESCRIPTOR);
            data.writeString(cmd);
            if (!b.transact(ShellService.TRANSACT_RUN, data, reply, 0)) {
                throw new RemoteException("服务未处理请求");
            }
            reply.readException();
            return reply.readInt();
        } finally {
            reply.recycle();
            data.recycle();
        }
    }

    private static final ServiceConnection CONN = new ServiceConnection() {
        @Override
        public void onServiceConnected(ComponentName name, IBinder service) {
            synchronized (LOCK) {
                remote = service;
                connected.countDown();
            }
        }

        @Override
        public void onServiceDisconnected(ComponentName name) {
            synchronized (LOCK) {
                remote = null;
            }
        }
    };
}
