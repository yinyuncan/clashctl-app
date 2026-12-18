package com.yuncan.clashctl;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Process;
import android.provider.Settings;

/** 代理地址配置 + Settings.Global.HTTP_PROXY 读写 + 保存/还原旧值。 */
public final class ProxyStore {

    public static final String DEFAULT_HOST = BuildConfig.DEFAULT_HOST;
    public static final int DEFAULT_PORT = BuildConfig.DEFAULT_PORT;

    private static final String PREFS = "clashctl";
    private static final String KEY_HOST = "proxy_host";
    private static final String KEY_PORT = "proxy_port";
    private static final String KEY_PREV = "saved_proxy";
    private static final String KEY_AUTO = "auto_mode";

    private ProxyStore() {}

    private static SharedPreferences prefs(Context c) {
        return c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    public static String host(Context c) {
        return prefs(c).getString(KEY_HOST, DEFAULT_HOST);
    }

    public static int port(Context c) {
        return prefs(c).getInt(KEY_PORT, DEFAULT_PORT);
    }

    public static String addr(Context c) {
        return host(c) + ":" + port(c);
    }

    public static void setAddr(Context c, String host, int port) {
        prefs(c).edit().putString(KEY_HOST, host).putInt(KEY_PORT, port).apply();
    }

    public static boolean isAuto(Context c) {
        return prefs(c).getBoolean(KEY_AUTO, false);
    }

    public static void setAuto(Context c, boolean on) {
        prefs(c).edit().putBoolean(KEY_AUTO, on).apply();
    }

    /** WRITE_SECURE_SETTINGS 经 adb pm grant 授予；checkPermission 能反映该状态。 */
    public static boolean isGranted(Context c) {
        return c.checkPermission("android.permission.WRITE_SECURE_SETTINGS",
                Process.myPid(), Process.myUid()) == PackageManager.PERMISSION_GRANTED;
    }

    public static String current(Context c) {
        return Settings.Global.getString(c.getContentResolver(), Settings.Global.HTTP_PROXY);
    }

    public static boolean isOn(Context c) {
        return addr(c).equals(current(c));
    }

    /** 开启：先保存现有值（除非已经是目标值），再写目标。写入失败（未授权）返回 false。 */
    public static boolean enable(Context c) {
        String cur = current(c);
        String target = addr(c);
        if (!target.equals(cur)) {
            SharedPreferences.Editor e = prefs(c).edit();
            if (cur == null) e.remove(KEY_PREV); else e.putString(KEY_PREV, cur);
            e.apply();
        }
        try {
            Settings.Global.putString(c.getContentResolver(), Settings.Global.HTTP_PROXY, target);
        } catch (SecurityException e) {
            return false;
        }
        return true;
    }

    /** 关闭：还原 enable 时保存的旧值（可能为 null），并清除保存。写入失败（未授权）返回 false。 */
    public static boolean disable(Context c) {
        String prev = prefs(c).getString(KEY_PREV, null);
        try {
            Settings.Global.putString(c.getContentResolver(), Settings.Global.HTTP_PROXY, prev);
        } catch (SecurityException e) {
            return false;
        }
        prefs(c).edit().remove(KEY_PREV).apply();
        return true;
    }

    public static boolean toggle(Context c) {
        return isOn(c) ? disable(c) : enable(c);
    }
}
